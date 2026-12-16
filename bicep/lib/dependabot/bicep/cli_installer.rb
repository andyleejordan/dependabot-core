# typed: strong
# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "uri"
require "sorbet-runtime"
require "dependabot/errors"
require "dependabot/registry_client"
require "dependabot/bicep/package_manager"
require "dependabot/bicep/version"

module Dependabot
  module Bicep
    class UnsupportedCliVersion < Dependabot::ToolVersionNotSupported
      extend T::Sig

      sig { returns(String) }
      def message
        "#{super}\n\nConfigure the `bicep-cli` ecosystem in `.github/dependabot.yml` " \
          "to update the pinned Bicep version automatically."
      end
    end

    class CliInstaller
      extend T::Sig

      DEFAULT_BICEP_PATH = "/opt/bicep/bicep"
      ALLOWED_DOWNLOAD_HOSTS = ["downloads.bicep.azure.com"].freeze

      sig { params(cache_dir: T.nilable(String)).void }
      def initialize(cache_dir: nil)
        @cache_dir = T.let(
          cache_dir || File.join(Dir.tmpdir, "dependabot-bicep-cli"),
          String
        )
      end

      sig { returns(String) }
      def default_cli_path
        env_path = ENV.fetch("BICEP_CLI_PATH", "").strip
        return env_path unless env_path.empty?
        return DEFAULT_BICEP_PATH if File.executable?(DEFAULT_BICEP_PATH)

        "bicep"
      end

      sig { params(resolved_version: String, download_url: T.nilable(String)).returns(String) }
      def ensure_version(resolved_version:, download_url:)
        validate_supported_version!(resolved_version)

        raise Dependabot::DependabotError, "No downloadUrl provided for Bicep CLI version #{resolved_version}" if
          download_url.nil? || download_url.strip.empty?

        validate_download_url!(download_url)

        target_path = cached_binary_path(resolved_version)
        return target_path if File.executable?(target_path)

        download_binary!(download_url, target_path)
        target_path
      end

      private

      sig { params(resolved_version: String).void }
      def validate_supported_version!(resolved_version)
        unless Version.correct?(resolved_version)
          raise Dependabot::DependabotError, "Invalid Bicep CLI version: #{resolved_version}"
        end

        min_version = Version.new(MINIMUM_SUPPORTED_CLI_VERSION)
        return if Version.new(resolved_version) >= min_version

        raise UnsupportedCliVersion.new(
          "Bicep",
          resolved_version,
          ">= #{MINIMUM_SUPPORTED_CLI_VERSION}"
        )
      end

      sig { params(download_url: String).void }
      def validate_download_url!(download_url)
        uri = URI.parse(download_url)
        return if uri.scheme == "https" && ALLOWED_DOWNLOAD_HOSTS.include?(uri.host)

        raise Dependabot::DependabotError, "Untrusted Bicep CLI download URL: #{download_url}"
      rescue URI::InvalidURIError
        raise Dependabot::DependabotError, "Invalid Bicep CLI download URL: #{download_url}"
      end

      sig { params(version: String).returns(String) }
      def cached_binary_path(version)
        safe_version = Version.new(version).to_s.gsub(/[^0-9A-Za-z._-]/, "_")
        File.join(@cache_dir, safe_version, "bicep")
      end

      sig { params(download_url: String, target_path: String).void }
      def download_binary!(download_url, target_path)
        response = Dependabot::RegistryClient.get(url: download_url)
        unless response.status == 200
          raise Dependabot::DependabotError,
                "Failed to download Bicep CLI from #{download_url} (HTTP #{response.status})"
        end

        FileUtils.mkdir_p(File.dirname(target_path))
        tmp_path = "#{target_path}.tmp.#{Process.pid}"
        begin
          File.binwrite(tmp_path, response.body)
          File.chmod(0o755, tmp_path)
          File.rename(tmp_path, target_path)
        ensure
          FileUtils.rm_f(tmp_path)
        end
      rescue Excon::Error::Timeout, Excon::Error::Socket
        raise Dependabot::PrivateSourceTimedOut, URI.parse(download_url).host || download_url
      end
    end
  end
end
