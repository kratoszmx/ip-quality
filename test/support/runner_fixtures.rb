# frozen_string_literal: true

require "timeout"
require "yaml"

# Clash Verge profile, cache and fake-Mihomo fixtures shared by the serial route
# command suite and the parallel runner lifecycle suite.
module RunnerFixtures
  def fixture_document
    {
      "mixed-port" => 7_897,
      "external-controller" => "127.0.0.1:9090",
      "tun" => { "enable" => true },
      "proxy-providers" => { "unused" => { "url" => "https://provider.test.invalid" } },
      "proxies" => [
        {
          "name" => "TransportLeaf",
          "type" => "socks5",
          "server" => "transport.test.invalid",
          "port" => 1_080
        },
        {
          "name" => "TargetLeaf",
          "type" => "ss",
          "server" => "target.test.invalid",
          "port" => 8_443,
          "cipher" => "aes-128-gcm",
          "password" => "fixture-secret-placeholder",
          "dialer-proxy" => "TransportLeaf"
        }
      ],
      "proxy-groups" => [
        {
          "name" => "FixtureGroup",
          "type" => "select",
          "proxies" => ["TargetLeaf"]
        }
      ],
      "rules" => ["MATCH,FixtureGroup"]
    }
  end

  # A real session whose fake Mihomo `-t` check exits with the given code.
  def leaf_session(directory, exit_code:)
    fake_mihomo = File.join(directory, "fake-mihomo")
    File.write(fake_mihomo, "#!/bin/zsh\nexit #{exit_code}\n")
    File.chmod(0o700, fake_mihomo)
    profile = IpQuality::ClashLeafProfile.new(
      IpQuality::ClashLeafProfile::Source.new("fixture", "fixture.yaml", fixture_document)
    )
    IpQuality::IsolatedMihomoSession.new(profile, "TargetLeaf", mihomo_path: fake_mihomo, temp_parent: directory)
  end

  def write_private_yaml(path, document)
    File.write(path, YAML.dump(document))
    File.chmod(0o600, path)
  end

  def isolated_runner_program
    <<~RUBY
      require "minitest/mock"
      load #{ReporterTestCase::RUNNER.inspect}
      # TMPDIR alone cannot override the production preferred workspace.
      # Keep the real session lifecycle, injecting only its existing temp_parent.
      constructor = IpQuality::IsolatedMihomoSession.method(:new)
      factory = lambda do |*arguments, **options|
        constructor.call(*arguments, **options.merge(temp_parent: ENV.fetch("IPQUALITY_TEST_TEMP_PARENT")))
      end
      IpQuality::IsolatedMihomoSession.stub(:new, factory) do
        command = IpQuality::RouteCommand.new(
          reporter_path: ENV.fetch("IPQUALITY_TEST_REPORTER")
        )
        exit(command.run([
          "--profile", ENV.fetch("IPQUALITY_TEST_PROFILE"),
          "--leaf", "TargetLeaf",
          "--mihomo", ENV.fetch("IPQUALITY_TEST_MIHOMO"),
          "--confirm-network-lookup", "-4"
        ]))
      end
    RUBY
  end

  def assert_removed_private_workspace(directory, config_path_file)
    workspace = File.dirname(File.read(config_path_file).strip)
    assert_equal File.realpath(directory), File.realpath(File.dirname(workspace))
    refute File.exist?(workspace), "the workspace actually used by Mihomo must be removed"
  end

  def write_loopback_fake_mihomo(path)
    File.write(path, <<~'ZSH')
      #!/bin/zsh
      emulate -LR zsh
      typeset config=''
      typeset test_only=0
      while (( $# > 0 )); do
        case "$1" in
          -f) config="$2"; shift 2 ;;
          -t) test_only=1; shift ;;
          *) shift ;;
        esac
      done
      print -r -- "$config" > "$IPQUALITY_TEST_MIHOMO_CONFIG_FILE"
      (( test_only == 1 )) && exit 0
      typeset port=''
      while IFS= read -r line; do
        [[ "$line" == 'mixed-port: '* ]] && port="${line#mixed-port: }"
      done < "$config"
      [[ "$port" == <1-65535> ]] || exit 64
      exec /usr/bin/ruby -rsocket -e '
        File.write(ENV.fetch("IPQUALITY_TEST_MIHOMO_PID_FILE"), Process.pid.to_s)
        Signal.trap("TERM") { exit }
        Signal.trap("HUP") { exit }
        TCPServer.new("127.0.0.1", Integer(ARGV.fetch(0)))
        sleep
      ' "$port"
    ZSH
    File.chmod(0o700, path)
  end

  def write_clash_verge_fixture(directory)
    profiles_directory = File.join(directory, "profiles")
    Dir.mkdir(profiles_directory, 0o700)
    write_private_yaml(File.join(profiles_directory, "remote.yaml"), fixture_document)
    write_private_yaml(File.join(profiles_directory, "active-local.yaml"), { "proxies" => [] })
    write_private_yaml(
      File.join(directory, "profiles.yaml"),
      {
        "current" => "fixture-active-local",
        "items" => [
          {
            "uid" => "fixture-active-local",
            "name" => "Active Local",
            "file" => "active-local.yaml",
            "type" => "local"
          },
          {
            "uid" => "fixture-remote",
            "name" => "Fixture Remote",
            "file" => "remote.yaml",
            "type" => "remote",
            "url" => "https://secret-subscription.test.invalid/token"
          }
        ]
      }
    )
  end

  def process_alive?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH
    false
  end

  def stop_test_child_from_pid_file(path)
    return unless File.file?(path)

    pid = Integer(File.read(path), 10)
    return unless process_alive?(pid)

    Process.kill("TERM", pid)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2
    until !process_alive?(pid) || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      sleep 0.05
    end
    Process.kill("KILL", pid) if process_alive?(pid)
  rescue ArgumentError, Errno::ESRCH, Errno::EPERM
    nil
  end
end
