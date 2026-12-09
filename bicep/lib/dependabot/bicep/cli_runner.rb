# typed: strict
# frozen_string_literal: true

require "json"
require "open3"
require "shellwords"
require "sorbet-runtime"
require "dependabot/errors"
require "dependabot/logger"
require "dependabot/shared_helpers"
require "dependabot/bicep/cli_installer"

module Dependabot
  module Bicep
    class CliRunner
      extend T::Sig

      SUPPORTED_SCHEMA_VERSION = 1

      RETRYABLE_CONFLICT_CODES = %w(bicep-version-conflict bicep-version-not-found).freeze

      class Location < T::Struct
        const :file, String
        const :line, Integer
        const :column, Integer
      end

      class CliError < T::Struct
        const :code, String
        const :message, String
        const :location, T.nilable(Location)
      end

      class BicepStatus < T::Struct
        const :running, T.nilable(String)
        const :satisfied, T.nilable(T::Boolean)
        const :resolved, T.nilable(String)
        const :download_url, T.nilable(String)
      end

      class DiscoveredOccurrence < T::Struct
        const :file, String
        const :line, Integer
        const :column, Integer
        const :raw_reference, String
        const :version, T.nilable(String)
        const :status, String
        const :reason, T.nilable(String)
      end

      class DiscoveredVersion < T::Struct
        const :version, String
        const :published_at, T.nilable(String)
      end

      class DiscoveredDependency < T::Struct
        const :kind, String
        const :type, T.nilable(String)
        const :name, String
        const :occurrences, T::Array[DiscoveredOccurrence]
        const :versions, T::Array[DiscoveredVersion]
      end

      class OutdatedResult < T::Struct
        const :schema_version, Integer
        const :bicep, T.nilable(BicepStatus)
        const :dependencies, T::Array[DiscoveredDependency]
        const :errors, T::Array[CliError]
        const :cli_path, String
        const :exit_status, Integer
      end

      class UpdateResult < T::Struct
        const :schema_version, Integer
        const :updated_files, T::Array[String]
        const :errors, T::Array[CliError]
        const :exit_status, Integer
      end

      class EntrypointDiscovery < T::Struct
        const :entrypoints, T::Array[String]
        const :result, OutdatedResult
      end

      sig { params(installer: T.nilable(CliInstaller)).void }
      def initialize(installer: nil)
        @installer = T.let(installer || CliInstaller.new, CliInstaller)
      end

      sig do
        params(
          working_directory: String,
          entrypoints: T::Array[String],
          kind: String,
          exclude_patterns: T::Array[String],
          cli_path: T.nilable(String)
        ).returns(T::Array[EntrypointDiscovery])
      end
      def discover(
        working_directory:,
        entrypoints:,
        kind:,
        exclude_patterns: [],
        cli_path: nil
      )
        return [] if entrypoints.empty?

        resolved_cli_path = cli_path || @installer.default_cli_path
        result = run_outdated(
          working_directory: working_directory,
          entrypoints: entrypoints,
          kind: kind,
          exclude_patterns: exclude_patterns,
          cli_path: resolved_cli_path
        )

        if retryable_conflict?(result) && entrypoints.length > 1
          return entrypoints.map do |entrypoint|
            single = discover_single_group(
              working_directory: working_directory,
              entrypoints: [entrypoint],
              kind: kind,
              exclude_patterns: exclude_patterns,
              cli_path: resolved_cli_path
            )
            EntrypointDiscovery.new(entrypoints: [entrypoint], result: single)
          end
        end

        final_result = apply_bootstrap_if_needed(
          result: result,
          working_directory: working_directory,
          entrypoints: entrypoints,
          kind: kind,
          exclude_patterns: exclude_patterns
        )
        raise_for_errors!(final_result.errors, final_result.exit_status, "outdated")
        [EntrypointDiscovery.new(entrypoints: entrypoints, result: final_result)]
      end

      sig do
        params(
          working_directory: String,
          entrypoints: T::Array[String],
          kind: String,
          exclude_patterns: T::Array[String],
          cli_path: T.nilable(String)
        ).returns(OutdatedResult)
      end
      def run_outdated(
        working_directory:,
        entrypoints:,
        kind:,
        exclude_patterns: [],
        cli_path: nil
      )
        binary = cli_path || @installer.default_cli_path
        args = ["dependency", "outdated", *entrypoint_args(entrypoints), "--kind", kind,
                *exclude_args(exclude_patterns), "--format", "json"]
        stdout, stderr, exit_status = execute(binary, args, working_directory)
        payload = parse_json!(stdout, stderr, exit_status, "outdated")

        ResultParser.parse_outdated_result(payload, binary, exit_status)
      end

      sig do
        params(
          working_directory: String,
          entrypoints: T::Array[String],
          target_dependency: String,
          from_version: T.nilable(String),
          exclude_patterns: T::Array[String],
          cli_path: T.nilable(String)
        ).returns(UpdateResult)
      end
      def run_update(
        working_directory:,
        entrypoints:,
        target_dependency:,
        from_version: nil,
        exclude_patterns: [],
        cli_path: nil
      )
        binary = cli_path || @installer.default_cli_path
        if target_dependency.start_with?("-")
          raise Dependabot::DependabotError, "Invalid Bicep dependency target: #{target_dependency}"
        end

        if from_version&.start_with?("-")
          raise Dependabot::DependabotError, "Invalid Bicep --from version: #{from_version}"
        end

        args = ["dependency", "update", *entrypoint_args(entrypoints), target_dependency]
        args.push("--from", from_version) if from_version && !from_version.empty?
        args.concat(exclude_args(exclude_patterns))
        args.push("--format", "json")

        stdout, stderr, exit_status = execute(binary, args, working_directory)
        payload = parse_json!(stdout, stderr, exit_status, "update")
        result = ResultParser.parse_update_result(payload, exit_status)
        raise_for_errors!(result.errors, result.exit_status, "update")
        result
      end

      private

      sig do
        params(
          working_directory: String,
          entrypoints: T::Array[String],
          kind: String,
          exclude_patterns: T::Array[String],
          cli_path: String
        ).returns(OutdatedResult)
      end
      def discover_single_group(working_directory:, entrypoints:, kind:, exclude_patterns:, cli_path:)
        result = run_outdated(
          working_directory: working_directory,
          entrypoints: entrypoints,
          kind: kind,
          exclude_patterns: exclude_patterns,
          cli_path: cli_path
        )
        final_result = apply_bootstrap_if_needed(
          result: result,
          working_directory: working_directory,
          entrypoints: entrypoints,
          kind: kind,
          exclude_patterns: exclude_patterns
        )
        raise_for_errors!(final_result.errors, final_result.exit_status, "outdated")
        final_result
      end

      sig do
        params(
          result: OutdatedResult,
          working_directory: String,
          entrypoints: T::Array[String],
          kind: String,
          exclude_patterns: T::Array[String]
        ).returns(OutdatedResult)
      end
      def apply_bootstrap_if_needed(result:, working_directory:, entrypoints:, kind:, exclude_patterns:)
        return result unless kind == "artifacts"
        return result unless result.errors.empty?

        bicep_status = result.bicep
        return result unless bicep_status && bicep_status.satisfied == false

        resolved = bicep_status.resolved
        return result if resolved.nil? || resolved.empty?

        pinned_cli_path = @installer.ensure_version(
          resolved_version: resolved,
          download_url: bicep_status.download_url
        )

        run_outdated(
          working_directory: working_directory,
          entrypoints: entrypoints,
          kind: kind,
          exclude_patterns: exclude_patterns,
          cli_path: pinned_cli_path
        )
      end

      sig { params(result: OutdatedResult).returns(T::Boolean) }
      def retryable_conflict?(result)
        result.errors.any? { |err| RETRYABLE_CONFLICT_CODES.include?(err.code) }
      end

      sig { params(entrypoints: T::Array[String]).returns(T::Array[String]) }
      def entrypoint_args(entrypoints)
        non_empty = entrypoints.reject(&:empty?)
        if non_empty.length == 1
          single = T.must(non_empty.first)
          return [single.start_with?("-") ? "./#{single}" : single]
        end

        non_empty.flat_map { |entrypoint| ["--pattern", entrypoint] }
      end

      sig { params(exclude_patterns: T::Array[String]).returns(T::Array[String]) }
      def exclude_args(exclude_patterns)
        exclude_patterns.reject(&:empty?).flat_map { |pattern| ["--exclude", pattern] }
      end

      sig { params(binary: String, args: T::Array[String], working_directory: String).returns([String, String, Integer]) }
      def execute(binary, args, working_directory)
        command = Shellwords.join([binary, *args])
        stdout, stderr, status = Open3.capture3(command, chdir: working_directory)
        [stdout, stderr, status.exitstatus || 1]
      rescue Errno::ENOENT => e
        raise Dependabot::DependabotError, "Bicep CLI executable not found (#{binary}): #{e.message}"
      end

      sig do
        params(
          stdout: String,
          stderr: String,
          exit_status: Integer,
          subcommand: String
        ).returns(T::Hash[String, T.anything])
      end
      def parse_json!(stdout, stderr, exit_status, subcommand)
        parsed = JSON.parse(stdout)
        unless parsed.is_a?(Hash)
          raise_subprocess_failure(
            subcommand,
            exit_status,
            "Expected JSON object from bicep dependency #{subcommand}",
            stderr
          )
        end

        schema_version = parsed["schemaVersion"]
        unless schema_version == SUPPORTED_SCHEMA_VERSION
          raise Dependabot::DependabotError,
                "Unsupported Bicep CLI dependency schemaVersion: #{schema_version.inspect} " \
                "(expected #{SUPPORTED_SCHEMA_VERSION})"
        end

        parsed
      rescue JSON::ParserError => e
        detail = stderr.strip.empty? ? e.message : stderr.strip
        raise_subprocess_failure(subcommand, exit_status, detail, stderr)
      end

      sig do
        params(
          subcommand: String,
          exit_status: Integer,
          message: String,
          stderr: String
        ).returns(T.noreturn)
      end
      def raise_subprocess_failure(subcommand, exit_status, message, stderr)
        raise SharedHelpers::HelperSubprocessFailed.new(
          message: "bicep dependency #{subcommand} failed (exit #{exit_status}): #{message}",
          error_context: {
            command: "bicep dependency #{subcommand}",
            fingerprint: "bicep dependency #{subcommand}",
            process_exit_value: exit_status.to_s,
            stderr_output: stderr[0..50_000]
          }
        )
      end

      sig { params(errors: T::Array[CliError], exit_status: Integer, subcommand: String).void }
      def raise_for_errors!(errors, exit_status, subcommand)
        return if errors.empty? && exit_status.zero?

        if errors.empty?
          raise_subprocess_failure(subcommand, exit_status, "Exited with status #{exit_status} and no errors", "")
        end

        error = T.must(errors.first)
        case error.code
        when "registry-auth-failed"
          raise Dependabot::PrivateSourceAuthenticationFailure, extract_source(error)
        when "registry-unreachable", "release-feed-unreachable"
          raise Dependabot::PrivateSourceTimedOut, extract_source(error)
        when "registry-lookup-failed", "cli-release-lookup-failed"
          source = extract_source(error)
          raise Dependabot::PrivateSourceTimedOut, source if error.message.match?(/timed?\s*out/i)

          raise Dependabot::PrivateSourceBadResponse.new(source, error.message)
        when "invalid-config", "config-read-failed", "bicep-version-invalid", "invalid-input"
          file_path = error.location&.file || "bicepconfig.json"
          raise Dependabot::DependencyFileNotParseable.new(file_path, error.message)
        when "bicep-version-conflict", "bicep-version-not-found"
          raise Dependabot::DependencyFileNotResolvable, error.message
        else
          raise Dependabot::DependabotError, "[#{error.code}] #{error.message}"
        end
      end

      sig { params(error: CliError).returns(String) }
      def extract_source(error)
        match = error.message.match(%r{https?://([^/\s'"]+)})
        return T.must(match[1]) if match

        host_match = error.message.match(%r{\b([a-zA-Z0-9.-]+\.[a-zA-Z]{2,})(?:/|:|\b)})
        return T.must(host_match[1]) if host_match

        "bicep registry"
      end
    end
  end
end

require "dependabot/bicep/cli_runner/result_parser"
