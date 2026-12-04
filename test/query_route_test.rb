# frozen_string_literal: true

require_relative "support/reporter_test_case"

class QueryRouteTest < ReporterTestCase
  parallelize_me!

  TARGET = "8.8.8.8"

  def test_ipqs_account_failure_reuses_direct_route_for_the_same_target_lookup
    report, text, calls = lookup
    assert_equal ["account|selected|4|system", "account|direct|4|alidns", "lookup|direct|4|alidns"], calls
    assert_equal "ok", report.dig("ProviderStatus", "IPQS")
    assert_equal "87", report.dig("Score", "IPQS")
    assert_equal "alidns", report.dig("Query", "IPQSDNS")
    assert_transport report, "IPQS", "direct_fallback", "tls_error"
    assert_includes text, "网络备援/可用"
    assert_includes text, "原通路TLS 握手失败"
    assert_includes text, "查询目标仍为所选 IP"
    assert_equal 1, File.read(@config).scan("/api/json/ip/fixturekey123/#{TARGET}?").length
  end

  def test_ipqs_lookup_failure_retries_only_the_lookup_and_keeps_ipv6_target
    target = "2606:4700:4700::1111"
    report, text, calls = lookup(stage: "lookup", target: target, family: "-6", language: "en")
    assert_equal ["account|selected|6|system", "lookup|selected|6|system", "lookup|direct|4|alidns"], calls
    assert_transport report, "IPQS", "direct_fallback", "tls_error"
    assert_equal "ok", report.dig("ProviderStatus", "IPQS")
    assert_includes text, "network fallback/available"
    assert_includes text, "original route TLS handshake failed"
    assert_includes text, "the selected target IP is unchanged"
    assert_equal 2, File.read(@config).scan("/api/json/ip/fixturekey123/#{target}?").length
  end

  def test_cloudflare_has_independent_route_state_and_preserves_target_validation
    report, text, calls = lookup(provider: "cloudflare", stage: "cloudflare")
    assert_equal ["cloudflare|selected|4|system", "cloudflare|direct|4|system"], calls
    assert_equal "ok", report.dig("ProviderStatus", "Cloudflare")
    assert_transport report, "Cloudflare", "direct_fallback", "tls_error"
    assert_includes text, "Cloudflare 查询通路"
    assert_includes text, "AS64500"
    assert_equal 2, File.read(@config).scan("ipv4=#{TARGET}").length
    refute_includes File.read(@arguments), "fixturetoken123"
    assert_nil report.dig("Query", "ProviderTransport", "IPQS", "Route")

    report, _text, _calls = lookup(provider: "cloudflare", stage: "cloudflare", wrong_target: true)
    assert_equal "invalid_response", report.dig("ProviderStatus", "Cloudflare")
    assert_transport report, "Cloudflare", "direct_fallback", "tls_error"
  end

  def test_a_failed_direct_fallback_is_bounded_and_cannot_supply_a_clean_score
    report, text, calls = lookup(direct_failure: true)
    assert_equal 2, calls.length
    assert_equal "tls_error", report.dig("ProviderStatus", "IPQS")
    assert_nil report.dig("Score", "IPQS")
    assert_transport report, "IPQS", "direct_fallback", "tls_error"
    assert_includes text, "网络备援/TLS 握手失败"
    refute_includes text, "网络备援/可用"
    # The direct fallback was the second try, so no same-route TLS retry follows.
    assert_equal [], report.dig("Query", "TransportRetry")
    refute_includes text, "重试一次"
  end

  # The retry decision is query_route.zsh's alone, so its matrix runs in one
  # process; the end-to-end cases above cover how reports present each outcome.
  def test_only_pre_http_connection_failures_on_a_proxied_route_retry_once_directly
    probe = <<~'ZSH'
      source "$1"; source "$2"; source "$3"
      calls="$4"
      shift 4
      unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy IPQUALITY_ISOLATED_EGRESS
      curl_with_secret_url(){
        if [[ " $* " == *" --proxy  --noproxy * "* ]];then
          print -rn -- direct, >> "$calls"
          print -rn -- $'{"ok":true}\n200'
          return 0
        fi
        print -rn -- selected, >> "$calls"
        print -rn -- "$wire"
        return "$code"
      }
      while (( $# ));do
        code="$1" wire="$2"
        if [[ "$3" == proxied ]];then export HTTPS_PROXY=http://127.0.0.1:1;else unset HTTPS_PROXY;fi
        shift 3
        : > "$calls"
        query_route_begin 4 system alidns
        query_route_request https://fixture.invalid/lookup 4096
        print -r -- "$?|${query_route[route]}|${query_route[primary_status]}|${provider_http_response[status]}|${$(<"$calls")%,}"
      done
    ZSH
    cases = {
      # Connection failures before any HTTP response: one direct retry.
      [35, "\n000", "proxied"] => "0|direct_fallback|tls_error|ok|selected,direct",
      [6, "\n000", "proxied"] => "0|direct_fallback|network_error|ok|selected,direct",
      [7, "\n000", "proxied"] => "0|direct_fallback|network_error|ok|selected,direct",
      [28, "\n000", "proxied"] => "0|direct_fallback|timeout|ok|selected,direct",
      [52, "\n000", "proxied"] => "0|direct_fallback|network_error|ok|selected,direct",
      [56, "\n000", "proxied"] => "0|direct_fallback|network_error|ok|selected,direct",
      # A direct run has no other route to try.
      [35, "\n000", "direct"] => "1|selected_route||tls_error|selected",
      # HTTP answers, certificates, size limits and late timeouts keep the route.
      [0, "unauthorized\n401", "proxied"] => "1|selected_route||http_401|selected",
      [0, "Sorry, you have been blocked by Cloudflare\n403", "proxied"] => "1|selected_route||cloudflare_blocked|selected",
      [0, "quota\n429", "proxied"] => "1|selected_route||rate_limited|selected",
      [60, "\n000", "proxied"] => "1|selected_route||tls_verification_failed|selected",
      [63, "\n000", "proxied"] => "1|selected_route||network_error|selected",
      [28, "partial response\n200", "proxied"] => "1|selected_route||timeout|selected"
    }
    Dir.mktmpdir("ipquality-query-route-") do |directory|
      stdout = zsh!(probe, COMMON_PROVIDER_LIBRARY, COMMON_HTTP_LIBRARY, QUERY_ROUTE_LIBRARY,
        File.join(directory, "calls"), *cases.keys.flatten.map(&:to_s))
      assert_equal cases.values, stdout.lines(chomp: true)
    end
  end

  def test_successful_proxy_route_needs_no_extra_request_or_direct_disclosure
    report, text, calls = lookup(stage: "none")
    assert_equal ["account|selected|4|system", "lookup|selected|4|system"], calls
    assert_equal "ok", report.dig("ProviderStatus", "IPQS")
    assert_transport report, "IPQS", "selected_route", nil
    refute_includes text, "网络备援"
  end

  private

  def assert_transport(report, provider, route, failure)
    assert_equal({"Route" => route, "OriginalRouteFailure" => failure, "TargetUnchanged" => true},
      report.dig("Query", "ProviderTransport", provider))
  end

  def lookup(provider: "ipqs", stage: "account", exit_code: 35, wire: "\n000", direct_failure: false,
             proxy: true, family: "-4", target: TARGET, language: "cn", wrong_target: false)
    root = reporter_workspace
    @arguments = File.join(root, "arguments")
    @config = File.join(root, "config-input")
    calls_path = File.join(root, "calls")
    report_path = File.join(root, "report.txt")
    [@arguments, @config, calls_path].each { |path| File.write(path, "") }
    File.unlink(report_path) if File.exist?(report_path)
    failure_path = File.join(root, "failure.txt")
    File.write(failure_path, wire)
    cloudflare_path = File.join(root, "cloudflare.json")
    response = JSON.parse(File.read(fixture_path("cloudflare/valid.json")))
    response["result"][0]["ip"] = wrong_target ? "1.1.1.1" : target
    File.write(cloudflare_path, JSON.generate(response))
    write_ipqs_key
    FileUtils.mkdir_p(File.join(root, "config", "ipquality"))
    credentials = File.join(root, "config", "ipquality", "credentials")
    File.write(credentials, "CLOUDFLARE_API_TOKEN=fixturetoken123\nCLOUDFLARE_ACCOUNT_ID=fixtureaccount123\n", perm: 0o600)
    write_fake_command("curl", <<~'ZSH')
      request=$(cat)
      print -rl -- "$@" >> "$IPQUALITY_TEST_ARGUMENTS"
      print -r -- "$request" >> "$IPQUALITY_TEST_CONFIG"
      phase=unknown transport=selected family=none dns=system
      case "$request" in
        */api/json/account/*)phase=account ;;
        */api/json/ip/*)phase=lookup ;;
        */intel/ip*)phase=cloudflare ;;
        *)print -r -- unexpected >> "$IPQUALITY_TEST_NETWORK_ATTEMPTS"; exit 97 ;;
      esac
      args=("$@")
      for ((i=1;i<=${#args};i++));do
        case "${args[$i]}" in
          --proxy) [[ "${args[$((i+1))]}" == '' ]]&&transport=direct ;;
          -4)family=4 ;;
          -6)family=6 ;;
          --doh-url)dns=alidns ;;
        esac
      done
      if [[ "$transport" == direct && "$*" != *'--noproxy *'* ]];then exit 98;fi
      print -r -- "$phase|$transport|$family|$dns" >> "$IPQUALITY_TEST_CALLS"
      if [[ ( "$transport" == selected && "$phase" == "$IPQUALITY_TEST_FAIL_STAGE" ) || ( "$transport" == direct && "$IPQUALITY_TEST_DIRECT_FAILURE" == 1 ) ]];then
        print -rn -- "$(<"$IPQUALITY_TEST_FAILURE")"
        exit "$IPQUALITY_TEST_EXIT"
      fi
      case "$phase" in
        account)print -rn -- $'{"success":true,"credits":100,"usage":1}\n200' ;;
        lookup)print -r -- "$(<"$IPQUALITY_TEST_RESPONSE")";print -rn -- 200 ;;
        cloudflare)print -r -- "$(<"$IPQUALITY_TEST_CLOUDFLARE")";print -rn -- 200 ;;
      esac
    ZSH
    env = NO_PROXY_ENV.merge(
      "IPQUALITY_TEST_ARGUMENTS" => @arguments, "IPQUALITY_TEST_CONFIG" => @config,
      "IPQUALITY_TEST_CALLS" => calls_path, "IPQUALITY_TEST_FAIL_STAGE" => stage,
      "IPQUALITY_TEST_FAILURE" => failure_path, "IPQUALITY_TEST_EXIT" => exit_code.to_s,
      "IPQUALITY_TEST_DIRECT_FAILURE" => direct_failure ? "1" : "0",
      "IPQUALITY_TEST_RESPONSE" => IPQS_FIXTURE,
      "IPQUALITY_TEST_CLOUDFLARE" => cloudflare_path)
    env.merge!("HTTPS_PROXY" => "http://127.0.0.1:1", "IPQUALITY_ISOLATED_EGRESS" => "1") if proxy
    stdout, stderr, status = run_script("--confirm-network-lookup", "--sources", provider,
      family, "-j", "-l", language, "-o", report_path, target, env: env)
    assert status.success?, stderr
    refute_match(/jq: error|ERROR:|fixturekey123|fixturetoken123/, stderr)
    refute_includes stdout, "fixturekey123"
    refute_includes stdout, "fixturetoken123"
    refute_includes File.read(@arguments), "fixturekey123"
    refute_includes File.read(@arguments), "--insecure"
    [JSON.parse(stdout), File.read(report_path), File.readlines(calls_path, chomp: true)]
  end
end
