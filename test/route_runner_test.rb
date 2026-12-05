# frozen_string_literal: true

require_relative "../runner/safe_snapshot"
require_relative "../runner/text"
require_relative "support/reporter_test_case"
require_relative "support/runner_fixtures"
require "minitest/mock"

# Runs serially: RouteCommand installs HUP/TERM handlers in this process, and
# some cases change ENV.
class RouteRunnerTest < ReporterTestCase
  include RunnerFixtures

  def test_cached_remote_subscription_is_resolved_without_using_the_active_profile
    Dir.mktmpdir("ip-quality-subscription-") do |directory|
      write_clash_verge_fixture(directory)
      catalog = IpQuality::SubscriptionCatalog.new(app_root: directory)
      source = catalog.source_for(catalog.entries.fetch(0))
      profile = IpQuality::ClashLeafProfile.new(source)

      assert_equal "cached remote subscription \"Fixture Remote\" (read-only snapshot)", source.description
      assert_equal %w[TransportLeaf TargetLeaf], profile.leaf_names
      refute_includes source.description, "https://"
    end
  end

  def test_default_flow_selects_subscription_then_leaf_without_repeating_the_leaf_count
    Dir.mktmpdir("ip-quality-subscription-select-") do |directory|
      write_clash_verge_fixture(directory)
      code, stdout, stderr = run_route([], stdin: "3\n2\n", app_root: directory)

      assert_equal 0, code
      ["Available test routes:", "Direct IP reputation report", "Specific IP lookup",
       "3  Cached subscription: Fixture Remote", "Available inline leaves", "exact leaf: TargetLeaf",
       "one direct IPv4 fallback queries the same leaf IP", "both route outcomes remain visible",
       "same provider also sees the system-route egress",
       "TLS handshake failure (no HTTP request sent): egress discovery repeats its round after 5 s, at most twice; " \
       "a failed source is retried once on the same leaf and IP after 5 s"].each { |text| assert_includes stdout, text }
      refute_match(/\d+ inline leaves/, stdout)
      assert_empty stderr
    end
  end

  def test_direct_plans_need_no_clash_cache_and_start_no_mihomo
    Dir.mktmpdir("ip-quality-direct-select-") do |directory|
      write_clash_verge_fixture(directory)
      code, stdout, stderr = run_route([], stdin: "1\n", app_root: directory)
      assert_equal 0, code
      ["Available test routes:", "Direct reputation route plan", "reputation only",
       "no temporary Mihomo process"].each { |text| assert_includes stdout, text }
      refute_includes stdout, "Available inline leaves"
      assert_empty stderr
    end

    code, stdout, stderr = run_route(["--direct", "-4"])
    assert_equal 0, code
    ["Direct reputation route plan", "current system route", "system-level VPN or TUN"].each do |text|
      assert_includes stdout, text
    end
    refute_match(/media\/AI|DNSBL/, stdout)
    assert_empty stderr

    # The plan names the IPQS DNS policy in force and explains only that one.
    dns_lines = {
      "auto" => "Direct IPv4 IPQS automatically uses AliDNS over verified HTTPS; IPv6 keeps system DNS.",
      "alidns" => "AliDNS DoH receives the IPQS hostname only; system DNS and the chosen route remain unchanged."
    }
    %w[auto alidns system].each do |policy|
      code, stdout, = run_route(policy == "auto" ? ["--direct"] : ["--direct", "--ipqs-dns", policy])
      assert_equal 0, code, policy
      assert_includes stdout, "IPQS DNS: #{policy}"
      dns_lines.each do |name, line|
        name == policy ? assert_includes(stdout, line, policy) : refute_includes(stdout, line, policy)
      end
    end
  end

  def test_live_direct_and_specific_ip_routes_clear_proxies_and_forward_report_options
    Dir.mktmpdir("ip-quality-direct-live-") do |directory|
      write_clash_verge_fixture(directory)
      fake_reporter = File.join(directory, "fake-reporter")
      arguments_file = File.join(directory, "arguments.txt")
      File.write(fake_reporter, <<~'ZSH')
        [[ -z "${HTTP_PROXY+x}${https_proxy+x}${No_PrOxY+x}" ]] || exit 71
        print -r -- "$@" > "$IPQUALITY_TEST_ARGUMENTS_FILE"
      ZSH
      File.chmod(0o700, fake_reporter)
      # [arguments, menu input, forwarded reporter arguments, stdout and stderr markers]
      cases = [
        [%w[--direct --confirm-network-lookup -4 -j], "", "--confirm-network-lookup --scope reputation -4 -j",
         [], ["no Mihomo process is started", "live Clash state was unchanged"]],
        [%w[--confirm-network-lookup -f], "1\n", "--confirm-network-lookup --scope reputation -4",
         ["Direct IP reputation report"], ["current system IPv4 route", "Direct reputation report finished"]],
        [%w[--confirm-network-lookup -4 -j -o report.json], "2\n12.217.32.68\n",
         "--confirm-network-lookup --scope reputation -4 -j -o report.json 12.217.32.68",
         ["Specific IP lookup", "Enter one public IP address"],
         ["Inspecting specific IP 12.217.32.68", "Specific-IP report finished"]],
        [%w[--direct --confirm-network-lookup -l EN --ipqs-dns system --sources ipinfo,ripestat], "",
         "--confirm-network-lookup --scope reputation -4 -l en --ipqs-dns system --sources ipinfo,ripestat",
         [], ["Direct reputation report finished"]]
      ]
      proxies = {"HTTP_PROXY" => "http://127.0.0.1:1", "https_proxy" => "http://127.0.0.1:2",
                 "No_PrOxY" => "fixture.invalid", "IPQUALITY_TEST_ARGUMENTS_FILE" => arguments_file}
      cases.each do |arguments, stdin, forwarded, menu, progress|
        code, stdout, stderr = with_environment(proxies) do
          run_route(arguments, stdin: stdin, app_root: directory, reporter_path: fake_reporter)
        end
        assert_equal 0, code, stderr
        assert_equal "#{forwarded}\n", File.read(arguments_file)
        menu.each { |text| assert_includes stdout, text }
        progress.each { |text| assert_includes stderr, text }
        refute_includes stdout, "Available inline leaves"
        assert_empty Dir.glob(File.join(directory, "ip-quality-leaf-*"))
      end
      assert_includes run_route(["-6"], stdin: "1\n", app_root: directory, reporter_path: fake_reporter)[1], "IPv6 route"
    end
  end

  def test_fixed_ip_builds_one_standard_report_without_a_batch
    workspace = reporter_workspace
    target = "12.217.32.68"
    report_path = File.join(workspace, "report.json")
    requests_path = File.join(workspace, "requests")
    write_fake_command("curl", <<~'ZSH')
      # One line per request; the --write-out argument itself contains a newline.
      print -r -- "${*//$'\n'/ }" >> "$IPQUALITY_TEST_REQUESTS"
      [[ "${@[-1]}" == "https://stat.ripe.net/data/network-info/data.json" ]] || exit 97
      print -r -- '{"status":"ok","data":{"prefix":"12.217.32.0/24","asns":[64500]}}'
      print -rn -- 200
    ZSH
    environment = {
      "PATH" => "#{workspace}/commands:#{ENV.fetch('PATH')}",
      "XDG_CONFIG_HOME" => File.join(workspace, "config"),
      "IPQUALITY_TEST_REQUESTS" => requests_path
    }
    code, stdout, stderr = with_environment(environment) do
      run_route(%W[--confirm-network-lookup --sources ripestat -4 -o #{report_path}], stdin: "2\n#{target}\n",
        app_root: workspace, reporter_path: File.join(workspace, "bin", "ip-quality"))
    end

    assert_equal 0, code, stderr
    assert_includes stdout, "Enter one public IP address"
    refute_includes stdout, "IPv4 /24 samples"
    assert_equal 1, File.readlines(requests_path).size
    assert_includes File.read(requests_path), "resource=#{target}"
    report = JSON.parse(File.read(report_path))
    assert_equal [target, "explicit_target", "12.217.32.0/24"],
      [report.dig("Head", "IP"), report.dig("Query", "TargetMode"), report.dig("Routing", "Prefix")]
    assert_equal 0o600, File.stat(report_path).mode & 0o777
    refute File.exist?(File.join(workspace, "reports"))
  end

  def test_usage_errors_stop_before_any_lookup
    Dir.mktmpdir("ip-quality-specific-ip-reject-") do |directory|
      write_clash_verge_fixture(directory)
      ["not-an-ip", "99.37.*.*", "12.217.32", "12.217.32.0/24", "12.217.32.68 1.1.1.1",
       "bad\xff".dup.force_encoding("UTF-8")].each do |input|
        code, _stdout, stderr = run_route([], stdin: "2\n#{input}\n", app_root: directory)
        assert_equal IpQuality::RouteCommand::EX_USAGE, code
        assert_includes stderr, "specific IP must be one valid public address"
      end
      code, _stdout, stderr = run_route(["-4"], stdin: "2\n2001:db8::1\n", app_root: directory)
      assert_equal IpQuality::RouteCommand::EX_USAGE, code
      assert_includes stderr, "conflicts with the selected address family"
      # Menu answers outside the listed numbers, and a leaf asked to use AliDNS,
      # which only the system route can (a leaf keeps its proxy's DNS).
      {
        [[], "9\n"] => "route selection must be a listed number",
        [[], "\n"] => "route selection must be a listed number",
        [%w[--leaf TargetLeaf], "0\n"] => "subscription selection must be a listed number",
        [["--subscription", "Fixture Remote", "--leaf", "TargetLeaf", "--ipqs-dns", "alidns"], ""] =>
          "--ipqs-dns alidns requires direct or specific-IP mode"
      }.each do |(arguments, stdin), message|
        code, _stdout, stderr = run_route(arguments, stdin: stdin, app_root: directory)
        assert_equal IpQuality::RouteCommand::EX_USAGE, code, arguments.join(" ")
        assert_includes stderr, message
      end
    end
    {
      %w[--direct --leaf TargetLeaf] => "--direct cannot be combined",
      %w[--profile p.yaml --subscription s] => "--profile and --subscription are mutually exclusive",
      %w[--list-subscriptions -4] => "--list-subscriptions cannot be combined",
      %w[--subscription s --list-leaves --leaf TargetLeaf] => "--list-leaves cannot be combined",
      %w[--profile p.yaml --leaf TargetLeaf --config-test-only --confirm-network-lookup] => "mutually exclusive",
      %w[-4 -6] => "-4 and -6 are mutually exclusive",
      %w[--select --direct] => "--select",
      %w[-l jp] => "unsupported language",
      %w[--sources ipinfo,bogus] => "sources must be all, independent, or:",
      %w[--sources ipinfo,] => "sources must be all, independent, or:",
      %w[--ipqs-dns doh] => "invalid argument: --ipqs-dns doh"
    }.each do |arguments, message|
      code, stdout, stderr = run_route(arguments)
      assert_equal IpQuality::RouteCommand::EX_USAGE, code, arguments.join(" ")
      assert_includes stderr, message
      assert_empty stdout
    end
  end

  # The runner exits with the reporter's own failure code, so callers and the
  # weekly job see a failed report; a reporter killed by a signal has no exit
  # code and becomes 1, never success.
  def test_reporter_exit_status_becomes_the_runner_exit_status
    Dir.mktmpdir("ip-quality-reporter-status-") do |directory|
      fake_reporter = File.join(directory, "fake-reporter")
      { "exit 0" => 0, "exit 40" => 40, "kill -KILL $$" => 1 }.each do |body, expected|
        File.write(fake_reporter, "#{body}\n")
        [%w[--direct --confirm-network-lookup], ["--confirm-network-lookup"]].each do |arguments|
          stdin = arguments.include?("--direct") ? "" : "2\n12.217.32.68\n"
          code, _stdout, stderr = run_route(arguments, stdin: stdin, reporter_path: fake_reporter)
          assert_equal expected, code, "#{body}: #{arguments.join(' ')}"
          assert_match(/(?:Direct reputation|Specific-IP) report finished/, stderr)
        end
      end
    end
  end

  # Each failure class has its own exit code. A Mihomo path that fails the
  # owner/mode check stops before any workspace exists (69), and an unexpected
  # error prints only its class (70), so a message carrying a path or secret
  # never reaches the terminal.
  def test_session_and_unexpected_failures_have_distinct_exit_codes
    Dir.mktmpdir("ip-quality-failure-codes-") do |directory|
      profile_path = File.join(directory, "profile.yaml")
      write_private_yaml(profile_path, fixture_document)
      shared_mihomo = File.join(directory, "shared-mihomo")
      File.write(shared_mihomo, "#!/bin/zsh\nexit 0\n")
      File.chmod(0o777, shared_mihomo)
      [File.join(directory, "missing-mihomo"), shared_mihomo].each do |mihomo|
        code, stdout, stderr = run_route(["--profile", profile_path, "--leaf", "TargetLeaf", "--mihomo", mihomo,
                                          "--config-test-only"])
        assert_equal IpQuality::RouteCommand::EX_UNAVAILABLE, code, File.basename(mihomo)
        assert_match(/\AERROR: /, stderr)
        assert_empty stdout
        assert_empty Dir.glob(File.join(directory, "ip-quality-leaf-*"))
      end

      failing = ->(*) { raise "token=fixture-secret-placeholder in /private/path" }
      code, stdout, stderr = IpQuality::SubscriptionCatalog.stub(:new, failing) { run_route(["--list-subscriptions"]) }
      assert_equal [IpQuality::RouteCommand::EX_SOFTWARE, "", "ERROR: route runner failed safely (RuntimeError).\n"],
        [code, stdout, stderr]
    end
  end

  # Without an injected parent, a leaf workspace goes under the owner's private
  # ~/tmp/work/infrastructure/network when that directory is a 0700 directory of
  # this user, and under the system temporary directory when it is shared or
  # missing.
  def test_leaf_workspace_prefers_the_owners_private_network_scratch_directory
    Dir.mktmpdir("ip-quality-temp-parent-") do |directory|
      home = File.join(directory, "home")
      private_parent = File.join(home, "tmp", "work", "infrastructure", "network")
      system_temporary = File.join(directory, "system-tmp")
      FileUtils.mkdir_p([private_parent, system_temporary])
      workspace_file = File.join(directory, "workspace")
      fake_mihomo = File.join(directory, "fake-mihomo")
      File.write(fake_mihomo, <<~ZSH, perm: 0o700)
        #!/bin/zsh
        while (( $# ));do [[ "$1" == -d ]] && print -r -- "$2" > #{workspace_file}; shift;done
      ZSH
      profile = IpQuality::ClashLeafProfile.new(
        IpQuality::ClashLeafProfile::Source.new("fixture", "fixture.yaml", fixture_document)
      )
      [[0o700, private_parent], [0o770, system_temporary], [:missing, system_temporary]].each do |mode, expected_parent|
        mode == :missing ? FileUtils.rm_rf(private_parent) : File.chmod(mode, private_parent)
        with_environment("HOME" => home, "TMPDIR" => system_temporary) do
          assert IpQuality::IsolatedMihomoSession.new(profile, "TargetLeaf", mihomo_path: fake_mihomo).configuration_test
        end
        used = File.read(workspace_file).strip
        assert_equal File.realpath(expected_parent), File.realpath(File.dirname(used)), mode.inspect
        refute File.exist?(used)
      end
    end
  end

  def test_non_interactive_listing_and_leaf_plans_use_exact_cached_names
    Dir.mktmpdir("ip-quality-cli-") do |directory|
      write_clash_verge_fixture(directory)
      code, stdout, stderr = run_route(["--list-subscriptions"], app_root: directory)
      assert_equal [0, "Cached remote subscriptions:\n  1  Fixture Remote\n", ""], [code, stdout.rstrip + "\n", stderr]
      code, stdout, = run_route(["--subscription", "Fixture Remote", "--list-leaves"], app_root: directory)
      assert_equal 0, code
      assert_match(/1  TransportLeaf\n  2  TargetLeaf/, stdout)
      code, stdout, = run_route(["--subscription", "Fixture Remote", "--leaf", "TargetLeaf", "-4"], app_root: directory)
      assert_equal 0, code
      ["no network access has occurred", 'source: cached remote subscription "Fixture Remote"',
       "exact leaf: TargetLeaf", "start gate: add --confirm-network-lookup"].each { |text| assert_includes stdout, text }
      # A leaf name without a subscription asks for the subscription first.
      code, stdout, = run_route(%w[--leaf TargetLeaf -4], stdin: "1\n", app_root: directory)
      assert_equal 0, code
      assert_match(/Cached remote subscriptions:\n  1  Fixture Remote\nSelect one subscription number: /, stdout)
      assert_includes stdout, "exact leaf: TargetLeaf"
      refute_includes stdout, "Available test routes:"
      {
        ["--subscription", "Missing", "--list-leaves"] => "no cached remote subscription has that exact name",
        ["--subscription", "Fixture Remote", "--leaf", "Target", "-4"] => "not one exact inline leaf"
      }.each do |arguments, message|
        code, stdout, stderr = run_route(arguments, app_root: directory)
        assert_equal IpQuality::RouteCommand::EX_NOINPUT, code, arguments.join(" ")
        assert_includes stderr, message
        assert_empty stdout
      end
    end
  end

  def test_config_test_only_runs_mihomo_check_without_listener_or_reporter
    Dir.mktmpdir("ip-quality-config-test-") do |directory|
      profile_path = File.join(directory, "profile.yaml")
      write_private_yaml(profile_path, fixture_document)
      arguments_file = File.join(directory, "mihomo-arguments")
      fake_mihomo = File.join(directory, "fake-mihomo")
      File.write(fake_mihomo, "#!/bin/zsh\nprint -r -- \"$@\" > #{arguments_file}\n", perm: 0o700)
      reporter = File.join(directory, "reporter-must-not-run")
      constructor = IpQuality::IsolatedMihomoSession.method(:new)
      factory = ->(*arguments, **options) { constructor.call(*arguments, **options.merge(temp_parent: directory)) }
      code, stdout, stderr = IpQuality::IsolatedMihomoSession.stub(:new, factory) do
        run_route(["--profile", profile_path, "--leaf", "TargetLeaf", "--mihomo", fake_mihomo, "--config-test-only"],
          reporter_path: reporter)
      end
      assert_equal 0, code, stderr
      assert_includes stdout, 'CONFIG TEST OK: exact leaf "TargetLeaf"'
      assert_match(/(?:\A|\s)-t(?:\s|\z)/, File.read(arguments_file))
      assert_empty Dir.glob(File.join(directory, "ip-quality-leaf-*"), File::FNM_DOTMATCH)
    end
  end

  def test_renderer_keeps_only_the_exact_leaf_and_recursive_dialer_dependencies
    source = IpQuality::ClashLeafProfile::Source.new("fixture", "fixture.yaml", fixture_document)
    profile = IpQuality::ClashLeafProfile.new(source)
    rendered = YAML.safe_load(profile.render("TargetLeaf", mixed_port: 45_678), aliases: true)

    assert_equal 45_678, rendered.fetch("mixed-port")
    assert_equal false, rendered.fetch("allow-lan")
    assert_equal "127.0.0.1", rendered.fetch("bind-address")
    assert_equal %w[TransportLeaf TargetLeaf], rendered.fetch("proxies").map { |entry| entry.fetch("name") }
    assert_equal "fixture-secret-placeholder", rendered.fetch("proxies").last.fetch("password")
    assert_equal ["TargetLeaf"], rendered.fetch("proxy-groups").first.fetch("proxies")
    assert_equal false, rendered.dig("profile", "store-selected")
    refute rendered.key?("external-controller")
    refute rendered.key?("tun")
    refute rendered.key?("proxy-providers")
  end

  def test_renderer_rejects_group_dependencies_and_non_exact_names
    document = fixture_document
    document["proxies"].last["dialer-proxy"] = "FixtureGroup"
    profile = IpQuality::ClashLeafProfile.new(
      IpQuality::ClashLeafProfile::Source.new("fixture", "fixture.yaml", document)
    )

    error = assert_raises(IpQuality::ClashLeafProfile::Error) do
      profile.render("TargetLeaf", mixed_port: 45_678)
    end
    assert_includes error.message, "depends on proxy group"
    assert_raises(IpQuality::ClashLeafProfile::Error) do
      profile.render("FixtureGroup", mixed_port: 45_678)
    end
  end

  def test_leaf_names_must_be_unique_printable_and_distinct_from_mihomo_builtins
    duplicate = fixture_document
    duplicate["proxies"] << duplicate["proxies"].last.dup
    builtin = fixture_document
    builtin["proxies"].first["name"] = "DIRECT"
    cases = [[duplicate, "duplicate leaf proxy name"], [builtin, "collides with Mihomo builtin"]]
    ["bad\nname", "葉" * 171].each do |name|
      document = fixture_document
      document["proxies"].first["name"] = name
      cases << [document, "bounded, printable name"]

      # Subscription names share the same printable byte limit.
      Dir.mktmpdir("ip-quality-subscription-name-") do |directory|
        write_clash_verge_fixture(directory)
        registry_path = File.join(directory, "profiles.yaml")
        registry = YAML.safe_load(File.read(registry_path))
        registry.fetch("items").last["name"] = name
        write_private_yaml(registry_path, registry)
        error = assert_raises(IpQuality::SubscriptionCatalog::Error) do
          IpQuality::SubscriptionCatalog.new(app_root: directory)
        end
        assert_includes error.message, "metadata is malformed"
      end
    end
    cases.each do |document, message|
      error = assert_raises(IpQuality::ClashLeafProfile::Error) do
        IpQuality::ClashLeafProfile.new(IpQuality::ClashLeafProfile::Source.new("fixture", "fixture.yaml", document))
      end
      assert_includes error.message, message
    end
  end

  # Profiles and the subscription registry are parsed as plain data: tags,
  # dates, aliases that loop, non-string keys and broken YAML each stop with
  # their own message, and the route command maps them to EX_NOINPUT.
  def test_profile_parser_rejects_recursive_aliases_and_non_mapping_roots
    Dir.mktmpdir("ip-quality-profile-parse-") do |directory|
      {
        "recursive.yaml" => ["proxies: &loop [*loop]\n", "recursive YAML aliases are not supported"],
        "non-mapping.yaml" => ["- not-a-profile\n", "profile root must be a YAML mapping"],
        "broken.yaml" => ["proxies: [\n", "profile YAML is not safely parseable: Psych::SyntaxError"],
        "dated.yaml" => ["created: 2026-12-05\n", "profile YAML is not safely parseable: Psych::DisallowedClass"],
        "integer-key.yaml" => ["1: one\n", "profile mapping keys must be strings"],
        "missing.yaml" => [nil, "missing"]
      }.each do |filename, (contents, message)|
        path = File.join(directory, filename)
        File.write(path, contents, perm: 0o600) if contents

        error = assert_raises(IpQuality::ClashLeafProfile::Error, filename) do
          IpQuality::ClashLeafProfile.from_file(path)
        end
        assert_includes error.message, message, filename
        code, stdout, stderr = run_route(["--profile", path, "--leaf", "TargetLeaf"])
        assert_equal [IpQuality::RouteCommand::EX_NOINPUT, ""], [code, stdout], filename
        assert_includes stderr, message, filename
      end

      document = fixture_document
      document["proxies"][1]["dialer-proxy"] = ""
      profile = IpQuality::ClashLeafProfile.new(IpQuality::ClashLeafProfile::Source.new("fixture", "f.yaml", document))
      error = assert_raises(IpQuality::ClashLeafProfile::Error) { profile.render("TargetLeaf", mixed_port: 7_890) }
      assert_includes error.message, "dialer-proxy must name one concrete proxy"

      Dir.mkdir(File.join(directory, "profiles"), 0o700)
      File.write(File.join(directory, "profiles.yaml"), "items: [\n", perm: 0o600)
      code, _stdout, stderr = run_route(["--list-subscriptions"], app_root: directory)
      assert_equal IpQuality::RouteCommand::EX_NOINPUT, code
      assert_includes stderr, "Clash subscription registry is not safely parseable: Psych::SyntaxError"
    end
  end

  def test_executable_entrypoint_resolves_libraries_outside_the_worktree
    Dir.mktmpdir("ip-quality-entrypoint-") do |directory|
      stdout, stderr, status = Open3.capture3(
        { "HOME" => directory }, RUNNER, "--direct", chdir: directory
      )
      assert status.success?, stderr
      assert_includes stdout, "no network access has occurred"
      assert_includes stdout, "current system IPv4 route"
      assert_empty stderr

      stdout, stderr, status = Open3.capture3(
        "/usr/bin/ruby", "--disable-gems", RUNNER, "--help", chdir: directory
      )
      assert status.success?, stderr
      assert_includes stdout, "--confirm-network-lookup"
      assert_empty stderr
    end
  end

  # An unconfirmed exact-leaf command only prints its plan; it also must match a
  # non-ASCII leaf when the caller's locale is POSIX.
  def test_unconfirmed_non_ascii_leaf_prints_a_plan_under_a_posix_caller_locale
    Dir.mktmpdir("ip-quality-leaf-locale-") do |directory|
      document = fixture_document
      document["proxies"][1]["name"] = "香港 01"
      document["proxy-groups"][0]["proxies"] = ["香港 01"]
      profile_path = File.join(directory, "profile.yaml")
      write_private_yaml(profile_path, document)
      environment = { "HOME" => directory, "LANG" => nil, "LC_ALL" => "C", "LC_CTYPE" => nil }

      stdout, stderr, status = Open3.capture3(
        environment, RUNNER, "--profile", profile_path, "--leaf", "香港 01", "-4", chdir: directory
      )

      assert status.success?, stderr
      ["no network access has occurred", "exact leaf: 香港 01",
       "live Clash profile/selection: read only and unchanged", "Ping0"].each { |text| assert_includes stdout, text }
      assert_empty stderr
      assert_empty Dir.glob(File.join(directory, "ip-quality-leaf-*"), File::FNM_DOTMATCH)
    end
  end

  # Both plans disclose the same-route TLS retry; only the direct plan discovers
  # an egress, so only it discloses the repeated discovery round.
  def test_runner_plans_disclose_the_reporter_source_catalog
    source_retry = "a failed source is retried once on the same route and target after 5 s"
    code, stdout, = run_route(["--sources", "dbip,ping0,ripestat"], stdin: "2\n8.8.8.8\n")
    assert_equal 0, code
    assert_includes stdout, "    DB-IP: not applicable to an explicit target"
    assert_includes stdout, "    Ping0: not applicable to an explicit target"
    assert_includes stdout, "    RIPEstat: routed prefix and origin ASN"
    refute_includes stdout, "IPQS:"
    assert_includes stdout,
      "  TLS handshake failure (no HTTP request sent): that source is retried once on the same route and target after 5 s\n" \
      "  reputation sources:"
    refute_includes stdout, "egress discovery repeats"

    code, stdout, = run_route(["--direct", "--sources", "independent"])
    assert_equal 0, code
    assert_includes stdout, "    DB-IP: visitor-egress demo; daily-limit errors get one same-route IPv4 public detail-page read in temporary hidden Chrome"
    refute_includes stdout, "Scamalytics"
    assert_includes stdout,
      "  TLS handshake failure (no HTTP request sent): egress discovery repeats its round after 5 s, at most twice; " \
      "#{source_retry}\n  reputation sources:"
  end

  def test_printable_text_checks_bytes_encoding_and_control_characters
    assert IpQuality::Text.printable?("香港 Leaf")
    assert IpQuality::Text.printable?("葉" * 170)
    refute IpQuality::Text.printable?("葉" * 171)
    assert IpQuality::Text.printable?("abc", max_bytes: 3)
    refute IpQuality::Text.printable?("abcd", max_bytes: 3)
    [nil, 123, "", "leaf\n", "leaf\t", "leaf\0", "\e[31mleaf", "bad\xFF"].each do |value|
      refute IpQuality::Text.printable?(value), value.inspect
    end
  end

  def test_snapshot_read_enforces_size_links_and_verify_only_keeps_file_policy
    Dir.mktmpdir("ip-quality-common-snapshot-") do |directory|
      path = File.join(directory, "fixture")
      File.write(path, "abcd")
      File.chmod(0o600, path)
      snapshot = IpQuality::SafeSnapshot.read(path, max_bytes: 4)
      assert_equal "abcd", snapshot.bytes
      assert snapshot.bytes.frozen?
      assert IpQuality::SafeSnapshot.same?(snapshot, IpQuality::SafeSnapshot.read(path))
      error = assert_raises(IpQuality::SafeSnapshot::Error) do
        IpQuality::SafeSnapshot.read(path, max_bytes: 3)
      end
      assert_equal :too_large, error.reason

      File.chmod(0o700, path)
      error = assert_raises(IpQuality::SafeSnapshot::Error) { IpQuality::SafeSnapshot.read(path) }
      assert_equal :unsafe_mode, error.reason
      verified = IpQuality::SafeSnapshot.read(path, allowed_modes: [0o700], max_bytes: nil)
      assert_nil verified.bytes
      assert_equal 0o700, verified.stat.mode & 0o777

      symlink = File.join(directory, "symlink")
      File.symlink(path, symlink)
      error = assert_raises(IpQuality::SafeSnapshot::Error) do
        IpQuality::SafeSnapshot.read(symlink, allowed_modes: [0o700], max_bytes: nil)
      end
      assert_equal :symlink, error.reason
      File.link(path, File.join(directory, "hard-link"))
      error = assert_raises(IpQuality::SafeSnapshot::Error) do
        IpQuality::SafeSnapshot.read(path, allowed_modes: [0o700], max_bytes: nil)
      end
      assert_equal :hard_link, error.reason

      File.rename(path, File.join(directory, "previous"))
      File.write(path, "abcd")
      File.chmod(0o600, path)
      refute IpQuality::SafeSnapshot.same?(snapshot, IpQuality::SafeSnapshot.read(path))
    end
  end
end
