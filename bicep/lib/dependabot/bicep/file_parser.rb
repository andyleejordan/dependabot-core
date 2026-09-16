# typed: strict
# frozen_string_literal: true

require "dependabot/dependency"
require "dependabot/file_parsers"
require "dependabot/file_parsers/base"
require "dependabot/bicep"
require "dependabot/bicep/package_manager"
require "dependabot/bicep/source_parser"
require "json"

module Dependabot
  module Bicep
    class FileParser < Dependabot::FileParsers::Base
      extend T::Sig

      require "dependabot/file_parsers/base/dependency_set"

      sig { returns(Dependabot::Ecosystem) }
      def ecosystem
        @ecosystem ||= T.let(
          Ecosystem.new(name: ECOSYSTEM, package_manager: BicepPackageManager.new),
          T.nilable(Ecosystem)
        )
      end

      sig { override.returns(T::Array[Dependabot::Dependency]) }
      def parse
        dependency_set = DependencySet.new

        bicep_files.each do |file|
          SourceParser.parse(file).each do |reference|
            dependency = dependency_from(file, reference)
            dependency_set << dependency if dependency
          end
        end

        dependency_set.dependencies
      end

      private

      sig do
        params(
          file: Dependabot::DependencyFile,
          parsed: T::Hash[String, Object]
        ).returns(T.nilable(Dependabot::Dependency))
      end
      def dependency_from(file, parsed)
        reference = T.cast(parsed.fetch("reference"), String)
        repository = resolve_reference(reference)
        return unless repository

        version = T.cast(parsed.fetch("version"), String)
        return unless Version.correct?(version)

        Dependency.new(
          name: "#{PUBLIC_REGISTRY}/#{repository}",
          version: version,
          package_manager: PACKAGE_MANAGER,
          requirements: [{
            requirement: version,
            file: file.name,
            groups: [],
            source: {
              type: "bicep_module",
              reference: reference,
              registry: PUBLIC_REGISTRY,
              repository: repository,
              version_start_utf16: parsed.fetch("versionStartUtf16").to_s,
              version_length_utf16: parsed.fetch("versionLengthUtf16").to_s
            }
          }]
        )
      end

      sig { params(reference: String).returns(T.nilable(String)) }
      def resolve_reference(reference)
        return resolve_explicit_reference(reference) if reference.start_with?("br:")
        return resolve_alias_reference(reference) if reference.start_with?("br/")

        nil
      end

      sig { params(reference: String).returns(T.nilable(String)) }
      def resolve_explicit_reference(reference)
        repository_with_tag = reference.delete_prefix("br:")
        repository, separator, = repository_with_tag.rpartition(":")
        return if separator.empty?
        return unless repository.start_with?("#{PUBLIC_REGISTRY}/#{PUBLIC_MODULE_PREFIX}")

        repository.delete_prefix("#{PUBLIC_REGISTRY}/")
      end

      sig { params(reference: String).returns(T.nilable(String)) }
      def resolve_alias_reference(reference)
        alias_and_path = reference.delete_prefix("br/")
        alias_name, path_and_tag = alias_and_path.split(":", 2)
        return unless alias_name && path_and_tag

        alias_details = aliases.fetch(alias_name) do
          raise Dependabot::DependencyFileNotEvaluatable, "Unknown Bicep registry alias '#{alias_name}'"
        end
        registry = alias_details.fetch("registry")
        module_path = alias_details["modulePath"]
        repository_path, separator, = path_and_tag.rpartition(":")
        return if separator.empty?

        repository = [module_path, repository_path].compact.reject(&:empty?).join("/")
        return unless registry == PUBLIC_REGISTRY && repository.start_with?(PUBLIC_MODULE_PREFIX)

        repository
      end

      sig { returns(T::Hash[String, T::Hash[String, String]]) }
      def aliases
        @aliases ||= T.let(load_aliases, T.nilable(T::Hash[String, T::Hash[String, String]]))
      end

      sig { returns(T::Hash[String, T::Hash[String, String]]) }
      def load_aliases
        built_in = {
          "public" => {
            "registry" => PUBLIC_REGISTRY,
            "modulePath" => "bicep"
          }
        }
        config_file = dependency_files.find { |file| file.name == "bicepconfig.json" }
        return built_in unless config_file

        config = JSON.parse(T.must(config_file.content))
        if config.key?("extends")
          raise Dependabot::DependencyFileNotEvaluatable,
                "Bicep config inheritance is not supported by this prototype"
        end

        configured = config.dig("moduleAliases", "br")
        return built_in unless configured.is_a?(Hash)

        configured.each_with_object(built_in) do |(name, value), result|
          unless value.is_a?(Hash) && value["registry"].is_a?(String)
            raise Dependabot::DependencyFileNotEvaluatable, "Invalid Bicep registry alias '#{name}'"
          end

          result[name] = {
            "registry" => value.fetch("registry"),
            "modulePath" => value.fetch("modulePath", "")
          }
        end
      rescue JSON::ParserError => e
        raise Dependabot::DependencyFileNotParseable, e.message
      end

      sig { returns(T::Array[Dependabot::DependencyFile]) }
      def bicep_files
        dependency_files.select { |file| file.name.end_with?(".bicep") }
      end

      sig { override.void }
      def check_required_files
        return if dependency_files.any? { |file| file.name.end_with?(".bicep") }

        raise Dependabot::DependencyFileNotFound.new(nil, "No .bicep files found")
      end
    end
  end
end

Dependabot::FileParsers.register("bicep", Dependabot::Bicep::FileParser)
