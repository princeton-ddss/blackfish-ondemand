require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'
require 'pathname'
require 'ostruct'
require 'erb'
require 'json'
require 'yaml'
require 'open3'
require 'shellwords'
require_relative '../lib/launch_settings'

class LauncherTest < Minitest::Test
  ROOT = Pathname.new(__dir__).parent

  def setup
    @directory = Pathname.new(Dir.mktmpdir('blackfish-launcher'))
    @app = @directory.join('app')
    @stage = @directory.join('session')
    FileUtils.mkdir_p([@app, @stage, @app.join('lib')])
    FileUtils.cp(ROOT.join('lib/launch_settings.rb'), @app.join('lib'))
    FileUtils.cp(ROOT.join('template/launch_helpers.sh'), @stage)
    FileUtils.cp(ROOT.join('template/prepare_profile.py'), @stage)
    @executable = @directory.join('shared installation/blackfish')
    FileUtils.mkdir_p(@executable.dirname)
    @executable.write(<<~'RUBY')
      #!/usr/bin/env ruby
      require 'json'
      case ARGV.first
      when 'version'
        puts "blackfish-ai #{ENV.fetch('ACTUAL_VERSION', '1.0.0a0')}"
      when 'init'
        File.write(ENV.fetch('ARGUMENTS_FILE'), JSON.generate(ARGV))
        exit ENV.fetch('INIT_EXIT', '0').to_i
      when 'profile'
        exit ENV.fetch('PROFILE_EXIT', '0').to_i
      when 'start'
        File.write(ENV.fetch('START_FILE'), ENV.fetch('BLACKFISH_HOME_DIR'))
        File.write('server-environment.json', JSON.generate(ENV.to_h.select { |key, _| %w[BLACKFISH_HOST BLACKFISH_PORT BLACKFISH_BASE_PATH BLACKFISH_DEBUG].include?(key) }))
        exit ENV.fetch('START_EXIT', '0').to_i
      else
        abort "Unexpected command: #{ARGV.inspect}"
      end
    RUBY
    @executable.chmod(0755)
    @cache = @directory.join('shared cache')
    # Values a site sub-app override would submit through the form.
    @context = OpenStruct.new(cluster: 'example-cluster', bc_num_hours: '1', blackfish_version: '1.0.0a0',
      home_dir: @directory.join('private home').to_s, blackfish_executable: @executable.to_s,
      blackfish_modules: '', cache_dir: @cache.to_s)
    FileUtils.mkdir_p(@cache)
    @environment = {'ARGUMENTS_FILE' => @stage.join('arguments.json').to_s,
      'START_FILE' => @stage.join('started').to_s, 'USER' => 'test-user'}
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  # Open OnDemand merges sub-app files with ActiveSupport's Hash#deep_merge.
  def deep_merge(base, override)
    base.merge(override) do |_, old, new|
      old.is_a?(Hash) && new.is_a?(Hash) ? deep_merge(old, new) : new
    end
  end

  def form_with(override_path)
    deep_merge(YAML.safe_load(render('form.yml.erb')), YAML.safe_load(ROOT.join(override_path).read))
  end

  # The submitted context: each listed field's (default) value.
  def context_from(form)
    values = form.fetch('form').to_h { |name| [name.to_sym, form.dig('attributes', name, 'value').to_s] }
    OpenStruct.new(values.merge(cluster: form['cluster']))
  end

  def render(file)
    # Open OnDemand sets the template filename and renders forms with no binding.
    # Do not leak test locals (such as root/session/context) into that context.
    if file == 'form.yml.erb'
      template = ERB.new(ROOT.join(file).read, trim_mode: '-')
      template.filename = @app.join('form.yml.erb').to_s
      return template.result(nil)
    end
    context = @context
    session = (@session ||= OpenStruct.new(app: OpenStruct.new(root: @app)))
    ERB.new(ROOT.join(file).read, trim_mode: '-').result(binding)
  end

  def prepare_scripts
    @session = OpenStruct.new(app: OpenStruct.new(root: @app))
    %w[before script after].each do |name|
      @stage.join("#{name}.sh").write(render("template/#{name}.sh.erb"))
    end
  end

  def run_shell(script, environment = {})
    Open3.capture3(@environment.merge(environment), 'bash', '-c', script, chdir: @stage.to_s)
  end

  def launcher(environment = {})
    prepare_scripts
    run_shell(<<~'BASH', environment)
      find_port() { echo 8123; }
      create_passwd() { printf '%032d' 0; }
      export host=node.example.edu
      source ./before.sh
      bash ./script.sh
    BASH
  end

  def wrapped_launcher(environment = {})
    prepare_scripts
    run_shell(<<~'BASH', environment)
      find_port() { echo 8123; }
      create_passwd() { printf '%032d' 0; }
      export host=node.example.edu
      source ./before.sh
      bash ./script.sh &
      SCRIPT_PID=$!
      curl() { return 1; }
      sleep() { command sleep 0.02; }
      clean_up() { wait "$SCRIPT_PID" 2>/dev/null || :; exit "$1"; }
      source ./after.sh
    BASH
  end

  def failure_messages
    @stage.join('launch-status.txt').read.lines.select { |line| line.include?('] Failed:') }
  end

  def test_example_overrides_resolve_to_valid_settings
    %w[config/examples/princeton-della.yml config/examples/module-site.yml].each do |path|
      form = form_with(path)
      context = context_from(form)
      refute_empty context.cluster.to_s, path
      assert_includes form.dig('attributes', 'blackfish_version', 'options').map(&:last), context.blackfish_version, path
      BlackfishLaunchSettings.resolve(context)
    end
  end

  def test_della_override_resolves_executable_modules_and_cache
    settings = BlackfishLaunchSettings.resolve(context_from(form_with('config/examples/princeton-della.yml')))
    assert_equal '/scratch/gpfs/DDSS/.blackfish/envs/1.0.0/bin/blackfish', settings.fetch('executable')
    assert_equal ['anaconda3/2024.6'], settings.fetch('modules')
    assert_equal '/scratch/gpfs/DDSS/.blackfish', settings.fetch('cache_dir')
  end

  def test_module_override_uses_generic_module_layout
    settings = BlackfishLaunchSettings.resolve(context_from(form_with('config/examples/module-site.yml')))
    assert_equal 'blackfish', settings.fetch('executable')
    assert_equal ['blackfish/2.0.0'], settings.fetch('modules')
  end

  def test_generic_form_without_site_override_is_rejected_with_cache_hint
    error = assert_raises(BlackfishLaunchSettings::Error) do
      BlackfishLaunchSettings.resolve(context_from(YAML.safe_load(render('form.yml.erb'))))
    end
    assert_includes error.message, 'cache_dir'
  end

  def test_override_sets_cluster_and_duration_without_replacing_field_list
    base = YAML.safe_load(render('form.yml.erb'))
    refute base.key?('cluster')
    form = form_with('config/examples/princeton-della.yml')
    assert_equal 'della-vis2', form.fetch('cluster')
    assert_equal base.fetch('form'), form.fetch('form')
    assert_equal 8, form['attributes']['bc_num_hours']['max']
    assert_equal true, form['attributes']['bc_num_hours']['required']
    assert_equal 'Duration', form['attributes']['bc_num_hours']['label']
  end

  def test_site_fields_are_hidden_and_not_cached
    form = YAML.safe_load(render('form.yml.erb'))
    %w[blackfish_executable blackfish_modules cache_dir].each do |name|
      assert_includes form['form'], name
      assert_equal 'hidden_field', form['attributes'][name]['widget']
      assert_equal false, form['attributes'][name]['cacheable']
    end
    assert_equal File.join(Dir.home, '.blackfish'), form['attributes']['home_dir']['value']
    assert_equal 'select', form['attributes']['blackfish_version']['widget']
  end

  def test_arguments_with_spaces_and_shell_metacharacters_are_literal
    @context.home_dir = @directory.join('home $(touch INJECTED); "quote"').to_s
    @context.cache_dir = @directory.join("cache `touch INJECTED` 'quote' %value").to_s
    FileUtils.mkdir_p(@context.cache_dir)
    output, error, status = launcher
    assert status.success?, "#{output}\n#{error}"
    arguments = JSON.parse(@stage.join('arguments.json').read)
    assert_equal @context.home_dir, arguments[arguments.index('--app-dir') + 1]
    assert_equal @context.home_dir, read_profiles.fetch('Default').fetch('home_dir')
    assert_equal @context.cache_dir, read_profiles.fetch('Default').fetch('cache_dir')
    assert_equal @context.home_dir, @stage.join('started').read
    refute @stage.join('INJECTED').exist?
    refute_includes output + error, '00000000000000000000000000000000'
  end

  def test_server_binds_all_interfaces_without_changing_proxy_path
    output, error, status = launcher
    assert status.success?, "#{output}\n#{error}"
    server = JSON.parse(@stage.join('server-environment.json').read)
    assert_equal '0.0.0.0', server.fetch('BLACKFISH_HOST')
    assert_equal '8123', server.fetch('BLACKFISH_PORT')
    assert_equal '/node/node.example.edu/8123', server.fetch('BLACKFISH_BASE_PATH')
    assert_equal '0', server.fetch('BLACKFISH_DEBUG')
  end

  def test_init_failure_does_not_start_server
    _, _, status = launcher('INIT_EXIT' => '1')
    refute status.success?
    refute @stage.join('started').exist?
    assert_match(/^\[.*\] Failed:/, @stage.join('launch-status.txt').read)
  end

  def test_profile_setup_failure_despite_successful_init_does_not_start_server
    _, _, status = launcher('PROFILE_EXIT' => '1')
    refute status.success?
    refute @stage.join('started').exist?
    assert_includes @stage.join('launch-status.txt').read, 'No usable default profile'
  end

  def test_wrong_installed_version_fails_before_initialization
    _, _, status = launcher('ACTUAL_VERSION' => '0.5.0')
    refute status.success?
    refute @stage.join('arguments.json').exist?
  end

  def test_missing_shared_executable_fails_before_initialization
    @context.blackfish_executable = '/nonexistent/blackfish'
    _, _, status = launcher
    refute status.success?
    refute @stage.join('arguments.json').exist?
    assert_includes @stage.join('launch-status.txt').read, 'unavailable'
  end

  def test_invalid_version_is_rejected_during_rendering
    @context.blackfish_version = '1.2.3; touch INJECTED'
    assert_raises(BlackfishLaunchSettings::Error) { render('template/before.sh.erb') }
  end

  def test_version_placeholder_is_substituted_in_executable
    @context.blackfish_executable = @executable.dirname.join('%{version}').to_s
    FileUtils.ln_s(@executable, @executable.dirname.join('1.0.0a0'))
    output, error, status = launcher
    assert status.success?, "#{output}\n#{error}"
  end

  def test_relative_home_is_rejected
    @context.home_dir = 'relative/home'
    _, _, status = launcher
    refute status.success?
    refute @stage.join('arguments.json').exist?
  end

  def test_nonexistent_cache_is_rejected
    @context.cache_dir = @directory.join('missing cache').to_s
    _, _, status = launcher
    refute status.success?
    refute @stage.join('arguments.json').exist?
  end

  def read_profiles
    script = "import configparser,json,sys; p=configparser.ConfigParser(); p.read(sys.argv[1]); print(json.dumps({s:dict(p[s]) for s in p.sections()}))"
    output, error, status = Open3.capture3('python3', '-c', script, File.join(@context.home_dir, 'profiles.cfg'))
    assert status.success?, error
    JSON.parse(output)
  end

  def write_profiles(contents)
    FileUtils.mkdir_p(@context.home_dir)
    Pathname.new(@context.home_dir).join('profiles.cfg').write(contents)
  end

  def test_fresh_home_creates_only_the_initial_profile
    output, error, status = launcher
    assert status.success?, "#{output}\n#{error}"
    profiles = read_profiles
    assert_equal ['Default'], profiles.keys
    assert_equal 'true', profiles.fetch('Default').fetch('default')
    assert_equal 'slurm', profiles.fetch('Default').fetch('schema')
    assert_equal 'localhost', profiles.fetch('Default').fetch('host')
    assert_equal 'test-user', profiles.fetch('Default').fetch('user')
    assert_equal @context.cache_dir, profiles.fetch('Default').fetch('cache_dir')
    assert_equal 0600, File.stat(File.join(@context.home_dir, 'profiles.cfg')).mode & 0777
  end

  def test_existing_explicit_default_and_configuration_are_preserved
    existing = "; user comments\n[research]\nschema = local\nhome_dir = /custom\ncache_dir = /custom/cache\ndefault = yes\n"
    write_profiles(existing)
    output, error, status = launcher
    assert status.success?, "#{output}\n#{error}"
    assert_equal existing, File.read(File.join(@context.home_dir, 'profiles.cfg'))
    profiles = read_profiles
    assert_equal 'yes', profiles.fetch('research').fetch('default')
    refute profiles.key?('Default')
    assert_equal '/custom/cache', profiles.fetch('research').fetch('cache_dir')
  end

  def test_legacy_default_without_flag_is_preserved
    write_profiles("[default]\nschema = local\nhome_dir = /custom\ncache_dir = /custom/cache\n")
    output, error, status = launcher
    assert status.success?, "#{output}\n#{error}"
    profiles = read_profiles
    assert_equal ['default'], profiles.keys
    refute profiles.fetch('default').key?('default')
    refute profiles.key?('Default')
  end

  def test_first_profile_fallback_without_flag_is_preserved
    write_profiles("[research]\nschema = local\nhome_dir = /custom\ncache_dir = /custom/cache\n")
    output, error, status = launcher
    assert status.success?, "#{output}\n#{error}"
    profiles = read_profiles
    assert_equal ['research'], profiles.keys
    refute profiles.key?('Default')
  end

  def test_existing_ondemand_profile_is_not_rewritten_or_revalidated_against_admin_cache
    existing = "[ondemand]\nschema = slurm\nhost = localhost\nuser = test-user\nhome_dir = /different/home\ncache_dir = /different/cache\ndefault = true\n"
    write_profiles(existing)
    @context.cache_dir = @directory.join('unavailable admin cache').to_s
    output, error, status = launcher
    assert status.success?, "#{output}\n#{error}"
    assert_equal existing, File.read(File.join(@context.home_dir, 'profiles.cfg'))
    assert @stage.join('started').exist?
  end

  def test_existing_custom_profile_skips_admin_cache_validation_and_adds_nothing
    existing = "[research]\nschema = local\nhome_dir = /custom\ncache_dir = /custom/cache\ndefault = true\n"
    write_profiles(existing)
    @context.cache_dir = @directory.join('missing admin cache').to_s
    output, error, status = launcher
    assert status.success?, "#{output}\n#{error}"
    assert_equal existing, File.read(File.join(@context.home_dir, 'profiles.cfg'))
    assert_equal ['research'], read_profiles.keys
  end

  def test_comments_without_profiles_create_initial_profile
    existing = "; first launch\n"
    write_profiles(existing)
    output, error, status = launcher
    assert status.success?, "#{output}\n#{error}"
    assert File.read(File.join(@context.home_dir, 'profiles.cfg')).start_with?(existing)
    assert_equal ['Default'], read_profiles.keys
  end

  def test_repeated_launch_does_not_duplicate_initial_profile
    _, _, status = launcher
    assert status.success?
    existing = File.read(File.join(@context.home_dir, 'profiles.cfg'))
    _, _, status = launcher
    assert status.success?
    assert_equal existing, File.read(File.join(@context.home_dir, 'profiles.cfg'))
  end

  def test_malformed_existing_profiles_fail_without_overwriting
    existing = "not an INI file\n"
    write_profiles(existing)
    _, _, status = launcher
    refute status.success?
    assert_equal existing, File.read(File.join(@context.home_dir, 'profiles.cfg'))
    refute @stage.join('started').exist?
  end

  def test_wrapper_retains_specific_admin_cache_failure_once
    @context.cache_dir = @directory.join('misspecified admin cache').to_s
    _, _, status = wrapped_launcher
    refute status.success?
    assert_equal 1, failure_messages.length
    assert_includes failure_messages.first, "Cannot create Default: the administrator's cache directory is missing or unreadable"
    assert_includes failure_messages.first, @context.cache_dir
    refute @stage.join('started').exist?
  end

  def test_wrapper_retains_default_profile_validation_failure_once
    existing = "[research]\nschema = unknown\ndefault = true\n"
    write_profiles(existing)
    _, _, status = wrapped_launcher('PROFILE_EXIT' => '1')
    refute status.success?
    assert_equal 1, failure_messages.length
    assert_includes failure_messages.first, 'No usable default profile is available'
    assert_equal existing, File.read(File.join(@context.home_dir, 'profiles.cfg'))
    refute @stage.join('started').exist?
  end

  def test_wrapper_retains_initialization_failure_once
    _, _, status = wrapped_launcher('INIT_EXIT' => '1')
    refute status.success?
    assert_equal 1, failure_messages.length
    assert_includes failure_messages.first, 'Could not initialize Blackfish application data'
    refute @stage.join('started').exist?
  end

  def test_wrapper_retains_server_failure_once
    _, _, status = wrapped_launcher('START_EXIT' => '1')
    refute status.success?
    assert_equal 1, failure_messages.length
    assert_includes failure_messages.first, 'Blackfish server exited with an error'
  end

  def test_after_hook_stops_on_recorded_failure_even_before_process_exits
    prepare_scripts
    _, _, status = run_shell(<<~'BASH')
      source ./launch_helpers.sh
      launch_error 'Original setup error'
      SCRIPT_PID=$$
      curl() { touch unexpected-probe; return 0; }
      clean_up() { exit "$1"; }
      source ./after.sh
    BASH
    refute status.success?
    assert_equal 1, failure_messages.length
    assert_includes failure_messages.first, 'Original setup error'
    refute @stage.join('unexpected-probe').exist?
    refute_includes @stage.join('launch-status.txt').read, 'Ready!'
  end

  def test_relative_or_missing_admin_cache_is_rejected_during_staging
    ['relative/cache', '', '  '].each do |cache|
      @context.cache_dir = cache
      assert_raises(BlackfishLaunchSettings::Error) { prepare_scripts }
    end
  end

  def test_invalid_duration_is_rejected_during_staging
    %w[0 -1 invalid].each do |hours|
      @context.bc_num_hours = hours
      assert_raises(BlackfishLaunchSettings::Error) { prepare_scripts }
    end
  end

  def test_modules_are_loaded_before_executable_is_used
    @context.blackfish_modules = 'python/3.12  blackfish/%{version}'
    prepare_scripts
    output, error, status = run_shell(<<~'BASH')
      module() { printf '%s\n' "$*" >> modules.log; }
      find_port() { echo 8123; }
      create_passwd() { printf '%032d' 0; }
      source ./before.sh
    BASH
    assert status.success?, "#{output}\n#{error}"
    assert_equal "purge\nload python/3.12 blackfish/1.0.0a0\n", @stage.join('modules.log').read
  end

  def test_invalid_installation_settings_are_rejected
    [{blackfish_executable: 'blackfish', blackfish_modules: ''},
     {blackfish_executable: 'relative/blackfish'},
     {blackfish_executable: '-x'},
     {blackfish_executable: ''},
     {blackfish_modules: '--help'}].each do |values|
      context = OpenStruct.new(@context.to_h.merge(values))
      assert_raises(BlackfishLaunchSettings::Error, values.inspect) { BlackfishLaunchSettings.resolve(context) }
    end
  end

  def test_after_hook_waits_for_http_readiness
    prepare_scripts
    output, error, status = run_shell(<<~'BASH')
      source ./launch_helpers.sh
      SCRIPT_PID=$$
      host=node.example.edu
      port=8123
      curl() { printf '%s\n' "$*" > probe.log; }
      clean_up() { exit "$1"; }
      source ./after.sh
    BASH
    assert status.success?, "#{output}\n#{error}"
    assert_includes @stage.join('launch-status.txt').read, 'Ready!'
    assert_includes @stage.join('probe.log').read, 'http://node.example.edu:8123/node/node.example.edu/8123/login'
  end

  def test_after_hook_detects_early_exit
    prepare_scripts
    _, _, status = run_shell(<<~'BASH')
      source ./launch_helpers.sh
      SCRIPT_PID=99999999
      clean_up() { exit "$1"; }
      source ./after.sh
    BASH
    refute status.success?
    assert_includes @stage.join('launch-status.txt').read, 'exited before becoming ready'
  end

  def test_after_hook_times_out_without_publishing_readiness
    prepare_scripts
    _, _, status = run_shell(<<~'BASH')
      source ./launch_helpers.sh
      SCRIPT_PID=$$
      curl() { return 1; }
      sleep() { SECONDS=$((SECONDS + 120)); }
      clean_up() { exit "$1"; }
      source ./after.sh
    BASH
    refute status.success?
    assert_includes @stage.join('launch-status.txt').read, 'did not respond within 120 seconds'
  end

  def test_shell_templates_parse
    prepare_scripts
    %w[before script after].each do |name|
      _, error, status = Open3.capture3('bash', '-n', @stage.join("#{name}.sh").to_s)
      assert status.success?, error
    end
  end

  def test_launch_status_preserves_timestamped_history_and_matches_output
    output, error, status = run_shell(<<~'BASH')
      source ./launch_helpers.sh
      launch_status 'Preparing data'
      launch_status 'Starting server'
      launch_status 'Ready!'
    BASH
    assert status.success?, error
    lines = @stage.join('launch-status.txt').read.lines
    assert_equal 3, lines.length
    assert_match(/\A\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\] Preparing data\n/, lines.first)
    assert_includes lines[1], 'Starting server'
    assert_includes lines.last, 'Ready!'
    assert_equal output, lines.join
  end

  def test_completed_card_preserves_recent_log_lines_and_escapes_them
    staged_root = @stage
    lines = (1..45).map { |number| "[2026-11-11 15:41:18] Step #{number} <Blackfish>\n" }
    stage_log = @stage.join('launch-status.txt')
    stage_log.write(lines.join)
    html = ERB.new(ROOT.join('completed.html.erb').read).result(binding)
    refute_includes html, 'Step 5 '
    assert_includes html, 'Step 6 &lt;Blackfish&gt;'
    assert_includes html, 'Step 45 &lt;Blackfish&gt;'
    refute_includes html, '<Blackfish>'
  end

  def test_status_html_is_escaped
    staged_root = @stage
    @stage.join('launch-status.txt').write('<script>alert(1)</script>')
    html = ERB.new(ROOT.join('completed.html.erb').read).result(binding)
    refute_includes html, '<script>'
    assert_includes html, '&lt;script&gt;'
  end

  def test_launch_status_card_renders_queued_and_starting_states
    stage = @stage
    view = Object.new
    view.define_singleton_method(:staged_root) { stage }
    view.define_singleton_method(:completed?) { false }
    view.define_singleton_method(:queued?) { true }
    template = ERB.new(ROOT.join('info.html.erb').read)
    assert_includes template.result(view.instance_eval { binding }), 'Waiting for a cluster node'
    view.define_singleton_method(:queued?) { false }
    stage.join('launch-status.txt').write('Starting <Blackfish>')
    html = template.result(view.instance_eval { binding })
    assert_includes html, 'Starting &lt;Blackfish&gt;'
    refute_includes html, 'Refresh this page'
    assert_includes html, 'role="log"'
    view.define_singleton_method(:completed?) { true }
    assert_empty template.result(view.instance_eval { binding }).strip
  end
end
