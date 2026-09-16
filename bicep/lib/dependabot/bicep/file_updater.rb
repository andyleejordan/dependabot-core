# typed: strict
# frozen_string_literal: true

require "dependabot/file_updaters"
require "dependabot/file_updaters/base"
require "dependabot/bicep/version"

module Dependabot
  module Bicep
    class FileUpdater < Dependabot::FileUpdaters::Base
      extend T::Sig

      class Replacement < T::Struct
        const :start, Integer
        const :length, Integer
        const :version, String
      end

      sig { override.returns(T::Array[Dependabot::DependencyFile]) }
      def updated_dependency_files
        dependency_files.filter_map do |file|
          replacements = replacements_for(file)
          next if replacements.empty?

          content = T.must(file.content).dup
          replacements.sort_by { |replacement| -replacement.start }.each do |replacement|
            content.bytesplice(
              replacement.start,
              replacement.length,
              replacement.version
            )
          end
          updated_file(file: file, content: content)
        end
      end

      private

      sig { params(file: Dependabot::DependencyFile).returns(T::Array[Replacement]) }
      def replacements_for(file)
        dependencies.flat_map do |dependency|
          previous = dependency.previous_requirements || []
          previous.zip(dependency.requirements).filter_map do |old_requirement, new_requirement|
            replacement_for(file, old_requirement, new_requirement)
          end
        end
      end

      sig do
        params(
          file: Dependabot::DependencyFile,
          old_requirement: T.nilable(Dependabot::DependencyRequirement),
          new_requirement: T.nilable(Dependabot::DependencyRequirement)
        ).returns(T.nilable(Replacement))
      end
      def replacement_for(file, old_requirement, new_requirement)
        return unless old_requirement && new_requirement
        return unless old_requirement.file == file.name

        old_version = old_requirement.requirement_string
        new_version = new_requirement.requirement_string
        return unless update_required?(old_version, new_version)

        start_utf16 = source_span_integer(old_requirement, "version_start_utf16")
        length_utf16 = source_span_integer(old_requirement, "version_length_utf16")
        start_byte = utf16_offset_to_byte(T.must(file.content), start_utf16)
        end_byte = utf16_offset_to_byte(T.must(file.content), start_utf16 + length_utf16)
        verify_version_span!(file, start_byte, end_byte, T.must(old_version))

        Replacement.new(start: start_byte, length: end_byte - start_byte, version: T.must(new_version))
      end

      sig { params(requirement: Dependabot::DependencyRequirement, key: String).returns(Integer) }
      def source_span_integer(requirement, key)
        value = requirement.source_string(key)
        unless value
          raise Dependabot::DependencyFileNotParseable,
                "Missing Bicep module source span field #{key.inspect}"
        end

        Integer(value, 10)
      rescue ArgumentError
        raise Dependabot::DependencyFileNotParseable,
              "Invalid Bicep module source span field #{key.inspect}: #{value.inspect}"
      end

      sig { params(old_version: T.nilable(String), new_version: T.nilable(String)).returns(T::Boolean) }
      def update_required?(old_version, new_version)
        return false unless old_version && new_version
        return false unless Version.correct?(old_version) && Version.correct?(new_version)

        Version.new(new_version) > Version.new(old_version)
      end

      sig { params(file: Dependabot::DependencyFile, start_byte: Integer, end_byte: Integer, version: String).void }
      def verify_version_span!(file, start_byte, end_byte, version)
        actual = T.must(file.content).byteslice(start_byte, end_byte - start_byte)
        return if actual == version

        raise Dependabot::DependencyFileNotParseable,
              "Bicep module version span no longer matches #{version.inspect} in #{file.name}"
      end

      sig { params(content: String, utf16_offset: Integer).returns(Integer) }
      def utf16_offset_to_byte(content, utf16_offset)
        units = 0
        bytes = 0
        content.each_char do |character|
          return bytes if units == utf16_offset

          units += character.ord > 0xFFFF ? 2 : 1
          bytes += character.bytesize
          break if units > utf16_offset
        end
        return bytes if units == utf16_offset

        raise Dependabot::DependencyFileNotParseable, "Invalid UTF-16 source span"
      end

      sig { override.void }
      def check_required_files
        return if dependency_files.any? { |file| file.name.end_with?(".bicep") }

        raise Dependabot::DependencyFileNotFound.new(nil, "No .bicep files found")
      end
    end
  end
end

Dependabot::FileUpdaters.register("bicep", Dependabot::Bicep::FileUpdater)
