# typed: strict
# frozen_string_literal: true

require "sorbet-runtime"

module Dependabot
  module Bicep
    class CliRunner
      module ResultParser
        extend T::Sig

        sig do
          params(
            payload: T::Hash[String, T.anything],
            cli_path: String,
            exit_status: Integer
          ).returns(OutdatedResult)
        end
        def self.parse_outdated_result(payload, cli_path, exit_status)
          OutdatedResult.new(
            schema_version: T.cast(payload["schemaVersion"], Integer),
            bicep: parse_bicep_status(payload["bicep"]),
            dependencies: parse_dependencies(payload["dependencies"]),
            errors: parse_errors(payload["errors"]),
            cli_path: cli_path,
            exit_status: exit_status
          )
        end

        sig { params(payload: T::Hash[String, T.anything], exit_status: Integer).returns(UpdateResult) }
        def self.parse_update_result(payload, exit_status)
          updated_files = string_array(payload["changedFiles"] || payload["updatedFiles"])

          UpdateResult.new(
            schema_version: T.cast(payload["schemaVersion"], Integer),
            updated_files: updated_files,
            errors: parse_errors(payload["errors"]),
            exit_status: exit_status
          )
        end

        sig { params(raw: T.anything).returns(T.nilable(BicepStatus)) }
        def self.parse_bicep_status(raw)
          case raw
          when Hash
            BicepStatus.new(
              running: optional_string(raw["running"]),
              satisfied: raw["satisfied"].nil? ? nil : raw["satisfied"] == true,
              resolved: optional_string(raw["resolved"]),
              download_url: optional_string(raw["downloadUrl"])
            )
          end
        end

        sig { params(raw_deps: T.anything).returns(T::Array[DiscoveredDependency]) }
        def self.parse_dependencies(raw_deps)
          hash_array(raw_deps).filter_map do |raw|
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
          hash_array(raw_occurrences).filter_map do |raw|
            location = parse_location(raw["location"])
            raw_ref = optional_string(raw["reference"] || raw["rawReference"])
            status = optional_string(raw["status"])
            next unless location && raw_ref && status

            DiscoveredOccurrence.new(
              file: location.file,
              line: location.line,
              column: location.column,
              raw_reference: raw_ref,
              version: optional_string(raw["version"]),
              status: status,
              reason: optional_string(raw["reason"])
            )
          end
        end

        sig { params(raw_versions: T.anything).returns(T::Array[DiscoveredVersion]) }
        def self.parse_versions(raw_versions)
          hash_array(raw_versions).filter_map do |raw|
            version = optional_string(raw["version"])
            next unless version

            DiscoveredVersion.new(
              version: version,
              published_at: optional_string(raw["publishedAt"])
            )
          end
        end

        sig { params(raw_errors: T.anything).returns(T::Array[CliError]) }
        def self.parse_errors(raw_errors)
          hash_array(raw_errors).filter_map do |raw|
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

            line = raw["line"]
            column = raw["column"]
            Location.new(
              file: file,
              line: line.is_a?(Integer) ? line : 1,
              column: column.is_a?(Integer) ? column : 1
            )
          end
        end

        sig { params(value: T.anything).returns(T.nilable(String)) }
        def self.optional_string(value)
          case value
          when String
            value
          end
        end

        sig { params(value: T.anything).returns(T::Array[T.anything]) }
        def self.array_of(value)
          case value
          when Array
            value
          else
            []
          end
        end

        sig { params(value: T.anything).returns(T::Array[T::Hash[T.anything, T.anything]]) }
        def self.hash_array(value)
          array_of(value).filter_map do |item|
            case item
            when Hash
              item
            end
          end
        end

        sig { params(value: T.anything).returns(T::Array[String]) }
        def self.string_array(value)
          array_of(value).filter_map { |item| optional_string(item) }
        end
      end
    end
  end
end
