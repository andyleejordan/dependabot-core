# typed: strong
# frozen_string_literal: true

require "sorbet-runtime"
require "dependabot/bicep/cli_runner"

module Dependabot
  module Bicep
    class CliRunner
      module ResultParser
        extend T::Sig

        sig { params(payload: T::Hash[String, T.anything], exit_status: Integer).returns(OutdatedResult) }
        def self.parse_outdated_result(payload, exit_status)
          OutdatedResult.new(
            schema_version: T.cast(payload["schemaVersion"], Integer),
            dependencies: parse_dependencies(payload["dependencies"]),
            errors: parse_errors(payload["errors"]),
            exit_status: exit_status
          )
        end

        sig { params(payload: T::Hash[String, T.anything], exit_status: Integer).returns(UpdateResult) }
        def self.parse_update_result(payload, exit_status)
          raw_changed = payload["changedFiles"]
          changed_files = case raw_changed
                          when Array then raw_changed.grep(String)
                          else []
                          end

          UpdateResult.new(
            schema_version: T.cast(payload["schemaVersion"], Integer),
            changed_files: changed_files,
            errors: parse_errors(payload["errors"]),
            exit_status: exit_status
          )
        end

        sig { params(raw_deps: T.anything).returns(T::Array[DiscoveredDependency]) }
        def self.parse_dependencies(raw_deps)
          hash_entries(raw_deps).filter_map do |raw|
            kind = optional_string(raw["kind"])
            name = optional_string(raw["name"])
            next unless kind && name

            DiscoveredDependency.new(
              kind: kind,
              type: optional_string(raw["type"]),
              name: name,
              occurrences: parse_occurrences(raw["occurrences"]),
              versions: parse_versions(raw["versions"])
            )
          end
        end

        sig { params(raw_occurrences: T.anything).returns(T::Array[DiscoveredOccurrence]) }
        def self.parse_occurrences(raw_occurrences)
          hash_entries(raw_occurrences).filter_map do |raw|
            location = parse_location(raw["location"])
            reference = optional_string(raw["reference"])
            status = optional_string(raw["status"])
            next unless location && reference && status

            DiscoveredOccurrence.new(
              file: location.file,
              line: location.line,
              column: location.column,
              reference: reference,
              version: optional_string(raw["version"]),
              status: status,
              reason: optional_string(raw["reason"])
            )
          end
        end

        sig { params(raw_versions: T.anything).returns(T::Array[DiscoveredVersion]) }
        def self.parse_versions(raw_versions)
          hash_entries(raw_versions).filter_map do |raw|
            version = optional_string(raw["version"])
            target = optional_string(raw["target"])
            next unless version && target

            DiscoveredVersion.new(
              version: version,
              target: target,
              published_at: optional_string(raw["publishedAt"])
            )
          end
        end

        sig { params(raw_errors: T.anything).returns(T::Array[CliError]) }
        def self.parse_errors(raw_errors)
          hash_entries(raw_errors).filter_map do |raw|
            code = optional_string(raw["code"])
            message = optional_string(raw["message"])
            next unless code && message

            CliError.new(
              code: code,
              message: message,
              location: parse_location(raw["location"])
            )
          end
        end

        sig { params(raw: T.anything).returns(T.nilable(Location)) }
        def self.parse_location(raw)
          case raw
          when Hash
            file = optional_string(raw["file"])
            return nil unless file

            Location.new(
              file: file,
              line: optional_integer(raw["line"]) || 1,
              column: optional_integer(raw["column"]) || 1
            )
          end
        end

        sig { params(value: T.anything).returns(T.nilable(String)) }
        def self.optional_string(value)
          case value
          when String then value
          end
        end

        sig { params(value: T.anything).returns(T.nilable(Integer)) }
        def self.optional_integer(value)
          case value
          when Integer then value
          end
        end

        sig { params(value: T.anything).returns(T::Array[T::Hash[T.anything, T.anything]]) }
        def self.hash_entries(value)
          case value
          when Array then value.grep(Hash)
          else []
          end
        end
      end
    end
  end
end
