# typed: strict
# frozen_string_literal: true

require "json"
require "sorbet-runtime"
require "dependabot/command_helpers"
require "dependabot/errors"
require "dependabot/shared_helpers"

module Dependabot
  module Bicep
    class CliRunner
      extend T::Sig

      require_relative "cli_runner/result_parser"

      SUPPORTED_SCHEMA_VERSION = 1
      DEFAULT_CLI_BINARY = "bicep"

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

      class DiscoveredOccurrence < T::Struct
        const :file, String
        const :line, Integer
        const :column, Integer
        const :reference, String
        const :version, T.nilable(String)
        const :status, String
        const :reason, T.nilable(String)
      end

      class DiscoveredVersion < T::Struct
        const :version, String
        const :target, String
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
        const :dependencies, T::Array[DiscoveredDependency]
        const :errors, T::Array[CliError]
        const :exit_status, Integer
      end

      class UpdateResult < T::Struct
        const :schema_version, Integer
        const :changed_files, T::Array[String]
        const :errors, T::Array[CliError]
        const :exit_status, Integer
      end

      sig { params(cli_path: T.nilable(String)).void }
      def initialize(cli_path: nil)
        @cli_path = T.let(cli_path || ENV.fetch("DEPENDABOT_BICEP_CLI_PATH", DEFAULT_CLI_BINARY), String)
      end

      sig do
        params(
          working_directory: String,
          entrypoints: T::Array[String],
          kind: String,
          exclude_patterns: T::Array[String]
        ).returns(OutdatedResult)
      end
      def run_outdated(working_directory:, entrypoints:, kind:, exclude_patterns: [])
        args = ["dependency", "outdated", *entrypoint_args(entrypoints), "--kind", kind,
                *exclude_args(exclude_patterns), "--format", "json"]
        stdout, stderr, exit_status = execute(args, working_directory, "outdated")
        payload = parse_json!(stdout, stderr, exit_status, "outdated")
        result = ResultParser.parse_outdated_result(payload, exit_status)
        raise_for_errors!(result.errors, result.exit_status, "outdated")
        result
      end

      sig do
        params(
          working_directory: String,
          entrypoints: T::Array[String],
          kind: String,
          target: String,
          from_version: T.nilable(String),
          exclude_patterns: T::Array[String]
        ).returns(UpdateResult)
      end
      def run_update(
        working_directory:,
        entrypoints:,
        kind:,
        target:,
        from_version: nil,
        exclude_patterns: []
      )
        raise Dependabot::DependabotError, "Invalid Bicep dependency target: #{target}" if target.start_with?("-")

        if from_version&.start_with?("-")
          raise Dependabot::DependabotError, "Invalid Bicep --from version: #{from_version}"
        end

        args = ["dependency", "update", *entrypoint_args(entrypoints), "--kind", kind, "--target", target]
        args.push("--from", from_version) if from_version && !from_version.empty?
        args.concat(exclude_args(exclude_patterns))
        args.push("--format", "json")

        stdout, stderr, exit_status = execute(args, working_directory, "update")
        payload = parse_json!(stdout, stderr, exit_status, "update")
        result = ResultParser.parse_update_result(payload, exit_status)
        raise_for_errors!(result.errors, result.exit_status, "update")
        result
      end

      private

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

      sig { params(args: T::Array[String], working_directory: String, subcommand: String).returns([String, String, Integer]) }
      def execute(args, working_directory, subcommand)
        env_cmd = T.let(
          [[@cli_path, @cli_path], *args, { chdir: working_directory }],
          T::Array[CommandHelpers::EnvCmdItem]
        )
        raw_stdout, raw_stderr, process, = CommandHelpers.capture3_with_timeout(
          env_cmd,
          timeout: CommandHelpers::TIMEOUTS::NETWORK
        )
        stderr = raw_stderr || ""

        if process.nil?
          raise Dependabot::DependabotError,
                "Failed to execute Bicep CLI (#{@cli_path}): #{stderr.strip}"
        end

        exit_status = process.exitstatus
        if exit_status == 124
          raise_subprocess_failure(subcommand, 124, stderr.strip.empty? ? "Command timed out" : stderr.strip, stderr)
        end

        [raw_stdout || "", stderr, exit_status]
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
        formatted = "[#{error.code}] #{error.message}"
        case error.code
        when "registry-auth-failed"
          raise Dependabot::PrivateSourceAuthenticationFailure, extract_source(error)
        when "registry-lookup-failed", "cli-release-lookup-failed"
          source = extract_source(error)
          raise Dependabot::PrivateSourceTimedOut, source if error.message.match?(/timed?\s*out/i)

          raise Dependabot::PrivateSourceBadResponse.new(source, formatted)
        when "bicep-version-invalid", "config-read-failed", "invalid-input"
          file_path = error.location&.file || "bicepconfig.json"
          raise Dependabot::DependencyFileNotParseable.new(file_path, formatted)
        when "ambiguous-dependency", "target-version-not-found", "non-comparable-tag",
             "non-exact-cli-pin", "no-matching-occurrences"
          raise Dependabot::DependencyFileNotResolvable, formatted
        else
          raise Dependabot::DependabotError, formatted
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
