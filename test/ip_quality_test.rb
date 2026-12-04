# frozen_string_literal: true

require_relative "support/reporter_test_case"

class IpQualityTest < ReporterTestCase
  parallelize_me!

  SOURCE_TLS_RETRY_PLAN = "  TLS handshake failure (no HTTP request sent): that source is retried once on the same route and target after 5 s"

  def test_default_reputation_plan_is_network_free_and_discloses_source_limits
    stdout, stderr, status = run_script

    assert status.success?, stderr
    assert_empty stderr
    [
      "no network access has occurred", "scope: reputation", "reputation sources:",
      "output: full IP addresses; local stdout/file only",
      "telemetry/report upload/downloaded CLI execution: disabled",
      "one direct IPv4 fallback, querying the same target IP",
      "same provider also sees the system-route egress",
      "visitor/self demos never switch routes", "--confirm-network-lookup",
      "    DB-IP: visitor-egress demo; daily-limit errors get one same-route IPv4 public detail-page read in temporary hidden Chrome",
      "    IPWHOIS: public website demo, one target lookup",
      "legacy Threat Score is retired",
      "    Ipregistry: official API, only with a configured key",
      "    Ping0: official free /geo endpoint", "not a risk score"
    ].each { |text| assert_includes stdout, text }
    ["media/AI sources:", "mail sources:", "DNSBL sources:"].each { |text| refute_includes stdout, text }
  end

  # Every scope discovers the egress, so every plan discloses the discovery
  # rounds; only scopes with reputation sources disclose the per-source retry.
  def test_each_scope_has_a_bounded_plan_and_retired_media_is_rejected
    discovery = "  egress discovery: a round lost to TLS handshake failures is repeated after 5 s, at most twice"
    {
      "reputation" => ["reputation sources:", SOURCE_TLS_RETRY_PLAN],
      "dnsbl" => ["DNSBL sources:"],
      "mail" => ["mail sources:"],
      "mail-dnsbl" => ["mail sources:", "DNSBL sources:"],
      "full" => ["reputation sources:", SOURCE_TLS_RETRY_PLAN, "mail sources:", "DNSBL sources:"]
    }.each do |scope, markers|
      stdout, stderr, status = run_script("--scope", scope)
      assert status.success?, "scope=#{scope}: #{stderr}"
      assert_empty stderr
      assert_includes stdout, "scope: #{scope}"
      ([discovery] + markers).each { |marker| assert_includes stdout, marker, scope }
      refute_includes stdout, "media/AI", scope
      refute_includes stdout, SOURCE_TLS_RETRY_PLAN, scope unless markers.include?(SOURCE_TLS_RETRY_PLAN)
    end
    _stdout, stderr, status = run_script("--scope", "media-ai")
    assert_equal 64, status.exitstatus
    assert_includes stderr, "unsupported scope"
    # --plan keeps a confirmed run network-free.
    stdout, stderr, status = run_script("--confirm-network-lookup", "--plan", "--scope", "full")
    assert status.success?, stderr
    assert_includes stdout, "no network access has occurred"
  end

  def test_option_parser_accepts_getopts_clusters_and_rejects_invalid_or_removed_flags
    [%w[-4fj], %w[-len -4], %w[-l en -E], %w[-4 -- 8.8.8.8]].each do |arguments|
      stdout, stderr, status = run_script(*arguments)
      assert status.success?, "#{arguments.join(' ')}: #{stderr}"
      assert_includes stdout, "query plan"
    end
    # Removed upstream mutation/remote-execution flags fail as disabled (64);
    # unsupported scope/family/target combinations keep their own gates.
    {
      %w[-p] => 1, %w[--bogus] => 1, %w[-o] => 1, %w[-4 8.8.8.8 1.1.1.1] => 1, %w[-l jp] => 1,
      %w[--scope dnsbl -6] => 61, %w[--scope mail 8.8.8.8] => 62,
      %w[-xhttp://127.0.0.1:1] => 64, %w[-y] => 64, %w[-M] => 64
    }.each do |arguments, code|
      stdout, stderr, status = run_script(*arguments)
      assert_equal code, status.exitstatus, arguments.join(" ")
      refute_includes stdout, "query plan", arguments.join(" ")
      assert_includes stderr, "disabled" if code == 64
    end
    help, errors, result = run_script("--help")
    assert result.success?, errors
    assert_includes help, "-l cn|en"
    version, errors, result = run_script("--version")
    assert result.success?, errors
    assert_match(/\Av\d{4}-\d{2}-\d{2}-standalone\.\d+\n\z/, version)
    stdout, stderr, status = run_script("--confirm-network-lookup", "--scope", "reputation", "-l", "jp")
    assert_equal 1, status.exitstatus
    assert_includes stdout, "不支持的参数"
    assert_empty stderr
  end

  def test_address_decimal_and_dnsbl_helpers_validate_their_inputs
    probe = <<~'ZSH'
      source "$1"
      check(){ "$@" && print -rn -- 1 || print -rn -- 0; }
      check is_valid_ipv4 198.51.100.23; check is_valid_ipv4 999.51.100.23
      check is_valid_ipv6 2001:4860:4860::8888; check is_valid_ipv6 2001:::1
      check is_private_ipv4 192.168.1.1; check is_private_ipv4 8.8.8.8
      check is_private_ipv6 2001:db8::1; check is_private_ipv6 2001:4860:4860::8888
      check is_nonnegative_decimal 0.25; check is_nonnegative_decimal '0; print unsafe'
      check is_signed_decimal -33.86; check is_signed_decimal '1; print unsafe'
      print
      printf '%s\n' Clean Clean Blacklisted Other Unknown | summarize_dnsbl_results
      (
        query_scope=reputation requested_ip=8.8.8.8
        IPV4check=1 IPV6check=1 IPV4work=0 IPV6work=0 ERRORcode=0
        prepare_explicit_target && print -r -- "$IPV4|$IPV4work|$IPV6check"
      )
    ZSH
    assert_equal ["101010101010", "5 2 1 1 1", "8.8.8.8|1|0"],
      zsh!(probe, SCRIPT).lines(chomp: true)
  end

  def test_plan_discloses_only_selected_sources_and_explicit_target_limits
    stdout, stderr, status = run_script("--sources", "ripestat,shodan")
    assert status.success?, stderr
    sources = stdout[/  reputation sources:\n((?:    .*\n)+)/, 1]
    assert_equal ["    RIPEstat", "    Shodan InternetDB"], sources.lines.map { |line| line.split(":").first }
    refute_includes stdout, "IPQS"
    refute_includes stdout, "Cloudflare APIs"

    stdout, stderr, status = run_script("--sources", "dbip,ping0,ipqs", "-4", "8.8.8.8")
    assert status.success?, stderr
    assert_includes stdout, "  target: explicit IP"
    assert_includes stdout, "    DB-IP: not applicable to an explicit target (visitor egress only); no request"
    assert_includes stdout, "    Ping0: not applicable to an explicit target"
    refute_includes stdout, "visitor-egress lookup"
    assert_includes stdout, "IPQS direct fallback uses AliDNS"
    # An explicit target skips egress discovery, so only the source retry applies.
    assert_includes stdout, SOURCE_TLS_RETRY_PLAN
    refute_includes stdout, "egress discovery: a round lost"
  end

  def test_non_public_ipv4_reference_boundaries
    ranges = File.readlines(File.join(ROOT, "ref", "non_public_ipv4.txt"), chomp: true)
      .reject { |line| line.empty? || line.start_with?("#") }
      .map { |cidr| IPAddr.new(cidr) }
    edges = ranges.flat_map do |network|
      first = network.to_range.first.to_i
      last = network.to_range.last.to_i
      [first - 1, first, last, last + 1].select { |value| value.between?(0, 2**32 - 1) }
    end.uniq.map { |value| IPAddr.new(value, Socket::AF_INET).to_s }
    probe = <<~'ZSH'
      source "$1"; shift
      for ip in "$@";do
        is_private_ipv4 "$ip" && print -r -- "$ip private" || print -r -- "$ip public"
      done
    ZSH
    expected = edges.map do |ip|
      address = IPAddr.new(ip)
      "#{ip} #{ranges.any? { |range| range.include?(address) } ? 'private' : 'public'}"
    end
    assert_equal expected, zsh!(probe, SCRIPT, *edges).lines(chomp: true)
    assert_includes expected, "100.63.255.255 public"
    assert_includes expected, "198.20.0.0 public"
  end

  def test_smtp_success_requires_a_greeting_line_not_a_220_substring
    probe = reporter_functions("smtp_greeting_received") + <<~'ZSH'
      for response in "$@";do smtp_greeting_received "$response"&&print -r -- yes||print -r -- no;done
    ZSH
    responses = [
      "220 mx.example.test ESMTP ready",
      "220-mx.example.test greeting\n220 ready",
      "nc: connectx to 2a00:1450:4220::1b port 25 (tcp) failed: Operation timed out",
      "421 4.7.0 Try again later (2201)",
      ""
    ]
    stdout, stderr, status = zsh(probe, *responses)
    assert status.success?, stderr
    assert_equal %w[yes yes no no no], stdout.split
  end

  def test_default_terminal_and_ansi_file_show_the_full_ipv6_address
    ip = "2606:4700:4700::1111"
    path = File.join(reporter_workspace, "ipv6.ansi")
    write_fake_command("curl", <<~'ZSH')
      [[ "${@[-1]}" == "https://ip.sb" ]] || exit 7
      print -r -- "2606:4700:4700::1111"
    ZSH
    stdout, stderr, status = run_script("--confirm-network-lookup", "--sources", "ripestat", "-6", "-o", path)

    assert status.success?, stderr
    assert_includes stdout, ip
    assert_equal stdout, File.read(path)
    assert_equal 0o600, File.stat(path).mode & 0o777
  end

  def test_concurrency_is_hard_bounded
    %w[0 51 nope].each do |value|
      _stdout, stderr, status = run_script("--scope", "dnsbl", "--dnsbl-concurrency", value)

      assert_equal 64, status.exitstatus, "value=#{value}"
      assert_includes stderr, "must be an integer from 1 through 50"
    end

    stdout, stderr, status = run_script("--scope", "dnsbl", "--dnsbl-concurrency", "50")
    assert status.success?, stderr
    assert_includes stdout, "DNSBL concurrency cap: 50"
  end

  def test_dnsbl_live_path_keeps_every_zone_result_with_a_fixture_dig
    write_fake_command("dig", <<~'ZSH')
      [[ " $* " == *' +noall +comments +answer '* ]]||exit 2
      local rcode=NOERROR
      local -a addresses
      case "$*" in
        *dnsbl-3.uceprotect.net*) addresses=(127.0.0.2) ;;
        *bl.spamcop.net*) addresses=(127.0.0.3) ;;
        *.b.barracudacentral.org*) exit 9 ;;
        *.vouch.dwl.spamhaus.org*) addresses=(127.255.255.254) ;;
        *.psbl.surriel.com*) addresses=(127.0.0.4 127.0.0.2) ;;
        *.dnsbl.dronebl.org*) addresses=(127.0.0.10 127.255.255.252) ;;
        *.bl.mailspike.net*) addresses=(198.105.244.11) ;;
        *.rbl.interserver.net*) addresses=(127.0.0.5 127.0.0.6) ;;
        *.all.spamrats.com*) rcode=SERVFAIL ;;
        *.auth.spamrats.com*) rcode=REFUSED ;;
        *) rcode=NXDOMAIN ;;
      esac
      print -r -- ";; ->>HEADER<<- opcode: QUERY, status: $rcode, id: 1"
      print -r -- ";; flags: qr rd ra; QUERY: 1, ANSWER: ${#addresses}, AUTHORITY: 0, ADDITIONAL: 0"
      for address in "${addresses[@]}";do
        print -r -- "fixture.example. 60 IN A $address"
      done
    ZSH
    output_path = File.join(reporter_workspace, "report.json")
    stdout, stderr, status = run_script(
      "--confirm-network-lookup", "--scope", "dnsbl",
      "--dnsbl-concurrency", "7", "-4", "-j", "-o", output_path, "12.217.32.68"
    )

    assert status.success?, stderr
    report = JSON.parse(stdout)
    assert_equal report, JSON.parse(File.read(output_path))
    assert_equal 0o600, File.stat(output_path).mode & 0o777
    assert_equal "12.217.32.68", report.dig("Head", "IP")
    dnsbl = report.dig("Mail", "DNSBlacklist")
    zones = File.readlines(DNSBL, chomp: true)
    assert_equal zones.sort, dnsbl.fetch("Results").keys.sort
    assert_equal zones.size, dnsbl.fetch("Total")
    assert_equal zones.size - 10, dnsbl.fetch("Clean"), dnsbl.fetch("Results").reject { |_zone, state| state == "Clean" }.inspect
    assert_equal 2, dnsbl.fetch("Marked")
    assert_equal 2, dnsbl.fetch("Blacklisted")
    assert_equal 6, dnsbl.fetch("Unknown")
    assert_equal "Blacklisted", dnsbl.dig("Results", "dnsbl-3.uceprotect.net")
    assert_equal "Marked", dnsbl.dig("Results", "bl.spamcop.net")
    assert_equal "Unknown", dnsbl.dig("Results", "b.barracudacentral.org")
    assert_equal "Unknown", dnsbl.dig("Results", "vouch.dwl.spamhaus.org")
    # Multi-record answers, a zone error among codes and a hijacked NXDOMAIN.
    assert_equal "Blacklisted", dnsbl.dig("Results", "psbl.surriel.com")
    assert_equal "Unknown", dnsbl.dig("Results", "dnsbl.dronebl.org")
    assert_equal "Unknown", dnsbl.dig("Results", "bl.mailspike.net")
    assert_equal "Marked", dnsbl.dig("Results", "rbl.interserver.net")
    assert_equal "Unknown", dnsbl.dig("Results", "all.spamrats.com")
    assert_equal "Unknown", dnsbl.dig("Results", "auth.spamrats.com")
    assert_includes stderr, "正在检测黑名单数据库"
  end

  def test_dnsbl_requires_a_successful_complete_dns_response_before_reporting_clean
    response = lambda do |rcode, records = [], flags: "qr rd ra", count: records.length|
      [";; ->>HEADER<<- opcode: QUERY, status: #{rcode}, id: 1",
        ";; flags: #{flags}; QUERY: 1, ANSWER: #{count}, AUTHORITY: 0, ADDITIONAL: 0",
        *records.map { |record| "fixture.example. 60 IN #{record}" }].join("\n")
    end
    cases = [
      [response.call("NXDOMAIN"), 0, "Clean"],
      [response.call("NOERROR"), 0, "Clean"],
      [response.call("SERVFAIL"), 0, "Unknown"],
      [response.call("REFUSED"), 0, "Unknown"],
      [response.call("NOTIMP"), 0, "Unknown"],
      [response.call("NOERROR"), 9, "Unknown"],
      ["", 0, "Unknown"],
      [";; no valid DNS header", 0, "Unknown"],
      [response.call("NOERROR", [], flags: "qr tc rd ra"), 0, "Unknown"],
      [response.call("NOERROR", [], flags: "rd ra"), 0, "Unknown"],
      [response.call("NOERROR", [], count: 1), 0, "Unknown"],
      [response.call("NOERROR", ["CNAME alias.example."]), 0, "Unknown"],
      [response.call("NOERROR", ["A 127.999.0.2"]), 0, "Unknown"],
      [response.call("NOERROR", ["A 127.0.0.2", "A 198.105.244.11"]), 0, "Unknown"],
      [response.call("NXDOMAIN", ["A 127.0.0.2"]), 0, "Unknown"],
      [response.call("NOERROR", ["A 127.0.0.4", "A 127.0.0.2"]), 0, "Blacklisted"],
      [response.call("NOERROR", ["A 127.0.0.2", "A 127.255.255.252"]), 0, "Unknown"],
      [response.call("NOERROR", ["A 127.0.0.4", "A 127.0.0.6"]), 0, "Marked"]
    ]
    probe = <<~'ZSH'
      source "$1"; shift
      while (( $# ));do dnsbl_response_state "$1" "$2"; shift 2;done
    ZSH
    actual = zsh!(probe, provider_library("dnsbl"), *cases.flat_map { |body, status, _state| [body, status.to_s] }).lines(chomp: true)
    assert_equal cases.map(&:last), actual
  end

  def test_mail_live_path_discovers_a_public_egress_and_probes_each_service_mx
    # Egress discovery skips private and malformed answers before the first public IPv4.
    write_fake_command("curl", <<~'ZSH')
      case "${@[-1]}" in
        https://ipinfo.io/ip) print -rn -- 10.0.0.1 ;;
        https://ip.sb) print -rn -- not-an-ip ;;
        https://ping0.cc) print -rn -- 12.217.32.68 ;;
        *) print -r -- "${@[-1]}" >> "$IPQUALITY_TEST_NETWORK_ATTEMPTS"; exit 7 ;;
      esac
    ZSH
    write_fake_command("dig", <<~'ZSH')
      case "$*" in
        '+short MX gmail.com') print -rl -- '20 mx2.gmail.test.' '10 mx1.gmail.test.' ;;
        '+short MX 163.com') print -r -- '10 mx.163.test.' ;;
      esac
    ZSH
    write_fake_command("nc", <<~'ZSH')
      print -r -- "$3" >> "$IPQUALITY_TEST_SMTP_HOSTS"
      case "$3" in
        smtp.mailgun.org|mx1.gmail.test.) print -r -- '220 fixture ESMTP' ;;
        *) print -r -- "nc: connectx to $3 port 25 (tcp) failed: Operation timed out" ;;
      esac
    ZSH
    hosts = File.join(reporter_workspace, "smtp-hosts")
    text_path = File.join(reporter_workspace, "mail.txt")
    stdout, stderr, status = run_script("--confirm-network-lookup", "--scope", "mail", "-4", "-j", "-o", text_path,
      env: {"IPQUALITY_TEST_SMTP_HOSTS" => hosts})

    assert status.success?, stderr
    report = JSON.parse(stdout)
    assert_equal "12.217.32.68", report.dig("Head", "IP")
    assert_equal true, report.dig("Mail", "Port25")
    assert_equal true, report.dig("Mail", "Gmail")
    %w[163 Outlook QQ].each { |service| assert_equal false, report.dig("Mail", service), service }
    # Only the lowest-preference MX is probed; services without MX make no SMTP call.
    assert_equal %w[smtp.mailgun.org mx1.gmail.test. mx.163.test.], File.readlines(hosts, chomp: true)
    text = File.read(text_path)
    assert_includes text, "12.217.32.68"
    assert_includes text, "本地25端口出站：可用"
    assert_match(/通信：.*\+Gmail.*-Outlook.*-163/, text)
  end

  def test_each_scope_requires_only_the_commands_it_runs
    Dir.mktmpdir("ipquality-commands-") do |directory|
      %w[curl jq].each { |name| File.write(File.join(directory, name), "", perm: 0o700) }
      probe = <<~'ZSH'
        source "$1"
        PATH="$2"
        for query_scope in reputation mail dnsbl mail-dnsbl full;do
          output=$(require_dependencies 2>&1)
          code=$?
          [[ -n "$output" ]] && print -r -- "${output%%$'\n'*}"
          print -r -- "$query_scope=$code"
        done
      ZSH
      assert_equal ["reputation=0",
        "ERROR: missing required commands: dig nc", "mail=69",
        "ERROR: missing required commands: dig xargs", "dnsbl=69",
        "ERROR: missing required commands: dig nc xargs", "mail-dnsbl=69",
        "ERROR: missing required commands: dig nc xargs", "full=69"], zsh!(probe, SCRIPT, directory).lines(chomp: true)
    end
  end

  def test_missing_live_dependency_stops_before_lookup_or_report_creation
    output_path = File.join(reporter_workspace, "must-not-exist.json")
    # Only the command tripwires are on PATH; jq and xargs are absent.
    stdout, stderr, status = run_script(
      "--confirm-network-lookup", "--scope", "dnsbl", "-4", "-j",
      "-o", output_path, "12.217.32.68",
      env: { "PATH" => File.join(reporter_workspace, "commands") }
    )

    assert_equal 69, status.exitstatus
    assert_includes stderr, "missing required commands: jq xargs"
    assert_empty stdout
    refute File.exist?(output_path)
  end

  def test_smtp_probe_uses_the_system_route_without_binding_the_public_nat_address
    function_source = reporter_functions("smtp_probe")

    Dir.mktmpdir("ipquality-smtp-route-test") do |directory|
      fake_nc = File.join(directory, "nc")
      arguments_file = File.join(directory, "arguments.txt")
      File.write(fake_nc, <<~'ZSH')
        #!/bin/zsh -f
        print -r -- "$@" > "$IPQUALITY_NC_ARGUMENTS_FILE"
        print -r -- "220 fixture SMTP"
      ZSH
      File.chmod(0o700, fake_nc)

      stdout, stderr, status = Open3.capture3(
        {
          "PATH" => "#{directory}:#{ENV.fetch("PATH")}",
          "IPQUALITY_NC_ARGUMENTS_FILE" => arguments_file
        },
        "/bin/zsh", "-f", "-c",
        'eval "$1"; IP=198.51.100.23; smtp_probe smtp.example 25 2',
        "smtp-system-route-test", function_source
      )

      assert status.success?, stderr
      assert_equal "-w 2 smtp.example 25\n", File.read(arguments_file)
      assert_equal "220 fixture SMTP\n", stdout
      refute_includes File.read(arguments_file), "198.51.100.23"
      assert_empty stderr
    end
  end

  def test_live_gates_stop_unsupported_family_interface_and_target_combinations_before_lookup
    {
      %w[--scope dnsbl -6] => [61, "DNSBL"],
      %w[--scope mail-dnsbl -6] => [61, "DNSBL"],
      ["--scope", "reputation", "-i", "en0 --proxy http://example.invalid"] => [7, "指定的网卡"],
      %w[--scope full 12.217.32.68] => [62, "指定公网IP仅支持信誉或DNSBL范围"],
      %w[--scope reputation -6 12.217.32.68] => [63, "IPv4/IPv6类型冲突"],
      %w[--scope reputation 192.168.1.10] => [2, "IP地址格式错误"]
    }.each do |arguments, (code, message)|
      stdout, stderr, status = run_script("--confirm-network-lookup", *arguments)
      assert_equal code, status.exitstatus, arguments.join(" ")
      assert_includes stdout, message, arguments.join(" ")
      assert_empty stderr, arguments.join(" ")
    end
  end

  # Private, malformed or failed discovery answers leave no tested IP, so the
  # run stops before any provider sees a request and before a report exists.
  def test_failed_egress_discovery_stops_before_provider_lookups_or_report_files
    discovery = File.join(reporter_workspace, "discovery")
    write_fake_command("curl", <<~'ZSH')
      print -r -- "${@[-1]}" >> "$IPQUALITY_TEST_DISCOVERY"
      case "$*" in
        *-s4*https://ipinfo.io/ip) print -rn -- 10.0.0.1 ;;
        *-s4*https://ip.sb) print -rn -- not-an-ip ;;
        *-s6*https://ip.sb) print -rn -- fd00::1 ;;
        *) exit 7 ;;
      esac
    ZSH
    ipv4 = %w[https://ipinfo.io/ip https://ip.sb https://ping0.cc https://icanhazip.com
              https://api64.ipify.org https://ifconfig.co https://ident.me]
    {
      %w[-4] => [40, "IPV4不可用", ipv4],
      %w[-6] => [60, "IPV6不可用", ipv4.drop(1)],
      [] => [7, "出口IP不存在", ipv4 + ipv4.drop(1)]
    }.each do |family, (code, message, requests)|
      File.write(discovery, "")
      output = File.join(reporter_workspace, "must-not-exist-#{code}.json")
      stdout, stderr, status = run_script("--confirm-network-lookup", *family, "-j", "-o", output,
        env: NO_PROXY_ENV.merge("IPQUALITY_TEST_DISCOVERY" => discovery))
      assert_equal code, status.exitstatus, family.inspect
      assert_includes stdout, message
      assert_equal requests, File.readlines(discovery, chomp: true), family.inspect
      refute File.exist?(output)
      assert_empty stderr
    end
  end

  # A leaf that drops for a few seconds fails all discovery endpoints at the TLS
  # handshake; that round is repeated after a pause, at most twice. A family with
  # no route fails to connect and is not repeated.
  def test_egress_discovery_repeats_a_round_lost_to_tls_handshake_failures
    probe = <<~'ZSH'
      source "$1"
      calls="$2"
      curl(){
        print -r -- "${@[-1]}" >> "$calls"
        case "$mode" in
          recover) (( $(grep -c "^https" "$calls") > 7 ))&&{ print -rn -- 12.217.32.68; return 0; }; return 35 ;;
          tls) return 35 ;;
          *) return 7 ;;
        esac
      }
      sleep(){ print -r -- "sleep $*" >> "$calls"; }
      show_progress(){ print -r -- "progress $1" >> "$calls"; }
      for mode family in recover 4 tls 4 refused 6;do
        : > "$calls"
        IPV4="" IPV6=""
        discover_egress "$family"
        result=$?
        print -r -- "$mode/$family:$result:${IPV4}${IPV6}:$(grep -c "^https" "$calls"):$(grep -c "^sleep 5" "$calls")"
        if [[ "$mode" == tls ]];then grep "^progress" "$calls";fi
      done
    ZSH
    lines = zsh!(probe, SCRIPT, File.join(reporter_workspace, "discovery-calls")).lines(chomp: true)
    progress = ->(round) { "progress IPv4 egress discovery: no endpoint answered and a TLS handshake failed; retrying in 5 s (round #{round} of 3)" }
    assert_equal ["recover/4:0:12.217.32.68:8:1", "tls/4:1::21:2", progress.(2), progress.(3), "refused/6:1::6:0"], lines
  end

  # A leaf that drops mid-run fails later sources at the TLS handshake, before
  # any HTTP request. Those get one same-route retry after a pause, and a retried
  # source that answers replaces its first failure (Shodan here); a timeout,
  # which may already have reached the provider, keeps its first answer.
  def test_tls_handshake_failures_get_one_same_route_retry_and_are_disclosed
    calls = File.join(reporter_workspace, "calls")
    report_path = File.join(reporter_workspace, "report.txt")
    write_fake_command("curl", <<~'ZSH')
      case "$*" in
        *stat.ripe.net*) source=ripestat body='{"status":"ok","data":{"prefix":"12.217.32.0/24","asns":[64500]}}' ;;
        *internetdb.shodan.io*) source=shodan body='{"ip":"12.217.32.68","ports":[22,443],"vulns":[],"tags":[],"hostnames":[]}' ;;
        *ipwhois.io*) source=ipwhois ;;
        *) source=other ;;
      esac
      print -r -- "$source" >> "$IPQUALITY_TEST_CALLS"
      if [[ "$source" == ipwhois ]];then
        print -rn -- $'\n000'
        exit 28
      fi
      if [[ -n "$body" && -e "$IPQUALITY_TEST_CALLS.$source" ]];then
        print -r -- "$body"
        print -rn -- 200
        exit 0
      fi
      : > "$IPQUALITY_TEST_CALLS.$source"
      print -rn -- $'\n000'
      exit 35
    ZSH
    write_fake_command("sleep", %q{print -r -- "sleep $*" >> "$IPQUALITY_TEST_CALLS"})
    stdout, stderr, status = run_script("--sources", "ipapi,ipwhois,ripestat,shodan", "--confirm-network-lookup",
      "-4", "-E", "-j", "-o", report_path, "12.217.32.68", env: NO_PROXY_ENV.merge("IPQUALITY_TEST_CALLS" => calls))
    assert status.success?, stderr
    assert_equal %w[other ipwhois ripestat shodan] + ["sleep 5"] + %w[other ripestat shodan],
      File.readlines(calls, chomp: true)
    report = JSON.parse(stdout)
    assert_equal %w[ipapi ripestat shodan], report.dig("Query", "TransportRetry")
    assert_equal ["tls_error", "timeout", "announced", "12.217.32.0/24"],
      [report.dig("ProviderStatus", "ipapi"), report.dig("ProviderStatus", "IPWhois"),
       report.dig("Routing", "Status"), report.dig("Routing", "Prefix")]
    assert_equal ["available", [22, 443]], report["Exposure"].values_at("Status", "Ports")
    text = File.read(report_path)
    assert_includes text, "3 source(s) whose first TLS handshake failed were retried once on the same route and target: " \
      "answered RIPEstat, Shodan InternetDB; still failing ipapi.is"
    assert_includes text, "Shodan: ports=22, 443 (count 2)"
    assert_includes text, "No usable data this run (not a clean result): ipapi.is, IPWHOIS"
  end
end
