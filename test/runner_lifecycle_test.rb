# frozen_string_literal: true

require_relative "support/reporter_test_case"
require_relative "support/runner_fixtures"

# Isolated Mihomo sessions and process-group shutdown. These cases spawn and
# signal only their own children and leave ENV and this process's signal
# handlers alone, so they run in parallel with the reporter suites; the route
# command itself stays in the serial route_runner_test.rb.
class RunnerLifecycleTest < ReporterTestCase
  include RunnerFixtures
  parallelize_me!

  def test_configuration_workspace_is_removed_after_success_and_failure
    Dir.mktmpdir("ip-quality-cleanup-") do |directory|
      assert leaf_session(directory, exit_code: 0).configuration_test
      assert_empty Dir.glob(File.join(directory, "ip-quality-leaf-*"))

      assert_raises(IpQuality::IsolatedMihomoSession::Error) do
        leaf_session(directory, exit_code: 9).configuration_test
      end
      assert_empty Dir.glob(File.join(directory, "ip-quality-leaf-*"))
    end
  end

  # The next session removes a workspace only when it is a real 0700 directory
  # owned by this user whose recorded owner process is gone. A live owner, a
  # loose mode, an unreadable marker or a symlink keep the entry untouched.
  def test_next_runtime_scavenges_dead_owned_workspace_without_touching_live_owner
    Dir.mktmpdir("ip-quality-stale-cleanup-") do |directory|
      dead_pid = 2_147_483_647
      dead_pid -= 1 while process_alive?(dead_pid)
      link_target = File.join(directory, "link-target")
      Dir.mkdir(link_target, 0o700)
      workspace = ->(name) { File.join(directory, "ip-quality-leaf-#{name}") }
      marked = lambda do |path, owner, mode: 0o700|
        Dir.mkdir(path, 0o700)
        File.write(File.join(path, ".ipquality-owner-pid"), "#{owner}\n", perm: 0o600)
        File.chmod(mode, path)
      end
      # [path, setup, kept?]
      cases = [
        [workspace.("#{dead_pid}-abandoned"), ->(path) { marked.(path, dead_pid) }, false],
        [workspace.("#{dead_pid}-unmarked"), ->(path) { Dir.mkdir(path, 0o700) }, false],
        [workspace.("#{Process.pid}-active"), ->(path) { marked.(path, Process.pid) }, true],
        [workspace.("#{dead_pid}-loose"), ->(path) { marked.(path, dead_pid, mode: 0o755) }, true],
        [workspace.("#{dead_pid}-garbled"), ->(path) { marked.(path, "not-a-pid") }, true],
        [workspace.("#{dead_pid}-link"), ->(path) { File.symlink(link_target, path) }, true]
      ]
      cases.each { |path, setup, _kept| setup.(path) }

      assert leaf_session(directory, exit_code: 0).configuration_test
      cases.each do |path, _setup, kept|
        assert_equal kept, File.exist?(path) || File.symlink?(path), File.basename(path)
      end
      assert Dir.exist?(link_target)
    end
  end

  def test_confirmed_exact_leaf_report_uses_only_the_isolated_loopback_proxy
    Dir.mktmpdir("ip-quality-leaf-isolation-") do |directory|
      profile_path = File.join(directory, "profile.yaml")
      fake_mihomo = File.join(directory, "fake-mihomo")
      fake_reporter = File.join(directory, "fake-reporter")
      mihomo_pid_file = File.join(directory, "mihomo.pid")
      reporter_pid_file = File.join(directory, "reporter.pid")
      config_path_file = File.join(directory, "config-path.txt")
      arguments_file = File.join(directory, "arguments.txt")
      write_private_yaml(profile_path, fixture_document)
      write_loopback_fake_mihomo(fake_mihomo)
      File.write(fake_reporter, <<~'ZSH')
        #!/bin/zsh
        emulate -LR zsh
        endpoint="${HTTP_PROXY-}"
        [[ "$endpoint" == http://127.0.0.1:<1-65535> ]] || exit 71
        [[ "$ALL_PROXY" == "$endpoint" && "$HTTPS_PROXY" == "$endpoint" ]] || exit 72
        [[ "$all_proxy" == "$endpoint" && "$http_proxy" == "$endpoint" && "$https_proxy" == "$endpoint" ]] || exit 73
        [[ "${HtTp_PrOxY+x}${No_PrOxY+x}${no_proxy+x}" == "" ]] || exit 74
        [[ "$IPQUALITY_ISOLATED_EGRESS" == 1 ]] || exit 75
        print -r -- $$ > "$IPQUALITY_TEST_REPORTER_PID_FILE"
        print -r -- "$@" > "$IPQUALITY_TEST_ARGUMENTS_FILE"
      ZSH
      File.chmod(0o700, fake_reporter)

      environment = {
        "HTTP_PROXY" => "http://inherited.test.invalid:1",
        "https_proxy" => "http://inherited.test.invalid:2",
        "HtTp_PrOxY" => "http://inherited.test.invalid:3",
        "No_PrOxY" => "inherited.test.invalid",
        "no_proxy" => "inherited.test.invalid",
        "IPQUALITY_TEST_TEMP_PARENT" => directory,
        "IPQUALITY_TEST_PROFILE" => profile_path,
        "IPQUALITY_TEST_MIHOMO" => fake_mihomo,
        "IPQUALITY_TEST_REPORTER" => fake_reporter,
        "IPQUALITY_TEST_MIHOMO_PID_FILE" => mihomo_pid_file,
        "IPQUALITY_TEST_REPORTER_PID_FILE" => reporter_pid_file,
        "IPQUALITY_TEST_MIHOMO_CONFIG_FILE" => config_path_file,
        "IPQUALITY_TEST_ARGUMENTS_FILE" => arguments_file
      }
      begin
        stdout, stderr, status = Open3.capture3(
          environment, "/usr/bin/ruby", "-e", isolated_runner_program
        )

        assert status.success?, stderr
        assert_empty stdout
        assert_equal "--confirm-network-lookup --scope reputation -4\n", File.read(arguments_file)
        assert File.file?(reporter_pid_file)
        assert File.file?(mihomo_pid_file)
        refute process_alive?(Integer(File.read(reporter_pid_file)))
        refute process_alive?(Integer(File.read(mihomo_pid_file)))
        assert_removed_private_workspace(directory, config_path_file)
        assert_empty Dir.glob(File.join(directory, "ip-quality-leaf-*"), File::FNM_DOTMATCH)
        assert_includes stderr, "Isolated Mihomo stopped"
      ensure
        stop_test_child_from_pid_file(reporter_pid_file)
        stop_test_child_from_pid_file(mihomo_pid_file)
      end
    end
  end

  def test_sigterm_stops_reporter_and_mihomo_then_removes_private_workspace
    Dir.mktmpdir("ip-quality-signal-cleanup-") do |directory|
      profile_path = File.join(directory, "profile.yaml")
      fake_mihomo = File.join(directory, "fake-mihomo")
      fake_reporter = File.join(directory, "fake-reporter")
      mihomo_pid_file = File.join(directory, "mihomo.pid")
      reporter_pid_file = File.join(directory, "reporter.pid")
      config_path_file = File.join(directory, "config-path.txt")
      write_private_yaml(profile_path, fixture_document)

      write_loopback_fake_mihomo(fake_mihomo)

      File.write(fake_reporter, <<~'ZSH')
        #!/bin/zsh
        print -r -- $$ > "$IPQUALITY_TEST_REPORTER_PID_FILE"
        while true; do
          /bin/sleep 1
        done
      ZSH
      File.chmod(0o700, fake_reporter)

      environment = {
        "IPQUALITY_TEST_PROFILE" => profile_path,
        "IPQUALITY_TEST_MIHOMO" => fake_mihomo,
        "IPQUALITY_TEST_REPORTER" => fake_reporter,
        "IPQUALITY_TEST_MIHOMO_PID_FILE" => mihomo_pid_file,
        "IPQUALITY_TEST_REPORTER_PID_FILE" => reporter_pid_file,
        "IPQUALITY_TEST_MIHOMO_CONFIG_FILE" => config_path_file,
        "IPQUALITY_TEST_TEMP_PARENT" => directory
      }
      runner_pid = Process.spawn(
        environment,
        "/usr/bin/ruby",
        "-e",
        isolated_runner_program,
        out: File::NULL,
        err: File::NULL
      )

      begin
        Timeout.timeout(15) do
          until File.file?(mihomo_pid_file) && File.file?(reporter_pid_file) &&
                !Dir.glob(File.join(directory, "ip-quality-leaf-*"), File::FNM_DOTMATCH).empty?
            sleep 0.05
          end
        end
        Process.kill("TERM", runner_pid)
        _waited_pid, status = Timeout.timeout(15, Timeout::Error, "runner did not exit within 15 seconds after TERM") do
          Process.wait2(runner_pid)
        end
        runner_pid = nil

        assert_equal 130, status.exitstatus
        Timeout.timeout(5) do
          until Dir.glob(File.join(directory, "ip-quality-leaf-*"), File::FNM_DOTMATCH).empty? &&
                !process_alive?(Integer(File.read(mihomo_pid_file))) &&
                !process_alive?(Integer(File.read(reporter_pid_file)))
            sleep 0.05
          end
        end
        assert_removed_private_workspace(directory, config_path_file)
      ensure
        if runner_pid && process_alive?(runner_pid)
          Process.kill("KILL", runner_pid)
          Process.waitpid(runner_pid)
        end
        stop_test_child_from_pid_file(reporter_pid_file)
        stop_test_child_from_pid_file(mihomo_pid_file)
      end
    end
  end

  # A Mihomo that exits instead of listening gets a fresh port a fixed number of
  # times; then the session fails without running the report and removes its
  # workspace. A session that never started offers no proxy environment.
  def test_session_that_never_listens_fails_after_bounded_attempts_and_cleans_up
    Dir.mktmpdir("ip-quality-no-listener-") do |directory|
      attempts = File.join(directory, "attempts")
      fake_mihomo = File.join(directory, "fake-mihomo")
      File.write(fake_mihomo, <<~ZSH, perm: 0o700)
        #!/bin/zsh
        [[ " $* " == *" -t "* ]] && exit 0
        print -r -- started >> #{attempts}
        exit 3
      ZSH
      profile = IpQuality::ClashLeafProfile.new(
        IpQuality::ClashLeafProfile::Source.new("fixture", "fixture.yaml", fixture_document)
      )
      session = IpQuality::IsolatedMihomoSession.new(profile, "TargetLeaf", mihomo_path: fake_mihomo,
                                                     temp_parent: directory)
      assert_raises(IpQuality::IsolatedMihomoSession::Error) { session.proxy_environment }

      reported = false
      error = assert_raises(IpQuality::IsolatedMihomoSession::Error) { session.with_running { reported = true } }
      limit = IpQuality::IsolatedMihomoSession::MAX_PORT_ATTEMPTS
      assert_includes error.message, "did not establish an owned loopback listener after #{limit} attempts"
      refute reported
      assert_equal limit, File.readlines(attempts).size
      assert_nil session.port
      assert_empty Dir.glob(File.join(directory, "ip-quality-leaf-*"), File::FNM_DOTMATCH)
    end
  end

  # Stopping the reporter or Mihomo signals its whole process group: a child
  # that exits on TERM returns at once and takes its own children along, one
  # that ignores TERM is killed when the timeout ends, and a child that was
  # already reaped is not an error.
  def test_process_group_stop_reaches_the_group_and_escalates_to_kill
    Dir.mktmpdir("ip-quality-process-group-") do |directory|
      grandchild_file = File.join(directory, "grandchild.pid")
      ready_file = File.join(directory, "ready")
      started = nil
      elapsed = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) - started }

      graceful = Process.spawn("/bin/zsh", "-fc",
        "trap 'exit 0' TERM; /bin/sleep 30 & print -r -- $! > #{grandchild_file}; wait", pgroup: true)
      Timeout.timeout(5) { sleep 0.02 until File.size?(grandchild_file) }
      grandchild = Integer(File.read(grandchild_file), 10)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      IpQuality::ProcessGroup.terminate(graceful, 5)
      assert_operator elapsed.(), :<, 2
      refute process_alive?(graceful)
      Timeout.timeout(5) { sleep 0.02 while process_alive?(grandchild) }

      stubborn = Process.spawn("/usr/bin/ruby", "-e",
        "Signal.trap('TERM', 'IGNORE'); File.write(ARGV[0], '1'); sleep 30", ready_file, pgroup: true)
      Timeout.timeout(5) { sleep 0.02 until File.size?(ready_file) }
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      IpQuality::ProcessGroup.terminate(stubborn, 0.3)
      assert_operator elapsed.(), :>=, 0.3
      refute process_alive?(stubborn)

      finished = Process.spawn("/usr/bin/true", pgroup: true)
      Process.wait(finished)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      IpQuality::ProcessGroup.terminate(finished, 5)
      assert_operator elapsed.(), :<, 1
    ensure
      [graceful, grandchild, stubborn].compact.each { |pid| Process.kill("KILL", pid) if process_alive?(pid) }
    end
  end
end
