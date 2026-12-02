# frozen_string_literal: true

require 'pathname'

# Resolves and validates launch settings from the submitted form values only.
# Site values reach the form through Open OnDemand sub-app overrides of
# form.yml.erb; there is no separate site configuration file.
#
# Hidden form fields are user-controllable, so these checks are about safe
# shell generation and clear errors, not authorization: the job runs as the
# submitting user either way.
module BlackfishLaunchSettings
  class Error < StandardError; end

  # Guarded: each staged template requires this file from the app root.
  VERSION_PATTERN = /\A[0-9][0-9A-Za-z.+-]*\z/.freeze unless const_defined?(:VERSION_PATTERN)
  PLACEHOLDER = '%{version}' unless const_defined?(:PLACEHOLDER)

  def self.resolve(context)
    version = context.blackfish_version.to_s.strip
    raise Error, "Invalid Blackfish version #{version.inspect}; relaunch and select a listed version" unless version.match?(VERSION_PATTERN)

    modules = context.blackfish_modules.to_s.gsub(PLACEHOLDER, version).split
    modules.each do |name|
      raise Error, "Invalid module name #{name.inspect} in blackfish_modules" if name.start_with?('-')
    end

    executable = context.blackfish_executable.to_s.strip.gsub(PLACEHOLDER, version)
    if executable.empty? || executable.start_with?('-') || executable.match?(/[\r\n]/)
      raise Error, 'blackfish_executable must name the Blackfish executable'
    end
    unless Pathname.new(executable).absolute? || (executable == 'blackfish' && !modules.empty?)
      raise Error, 'blackfish_executable must be an absolute path, or "blackfish" when blackfish_modules provide it'
    end

    cache_dir = context.cache_dir.to_s.strip
    unless !cache_dir.empty? && Pathname.new(cache_dir).absolute? && !cache_dir.match?(/[\r\n]/)
      raise Error, 'cache_dir is not configured: the site sub-app override must set attributes.cache_dir.value to an absolute shared cache path'
    end

    hours = Integer(context.bc_num_hours.to_s, 10)
    raise Error, 'Requested duration must be a positive number of hours' unless hours.positive?

    { 'version' => version, 'executable' => executable, 'modules' => modules, 'cache_dir' => cache_dir }
  rescue ArgumentError
    raise Error, 'Requested duration must be a positive integer number of hours'
  end
end
