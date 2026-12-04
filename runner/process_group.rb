# frozen_string_literal: true

module IpQuality
  # Stops a child spawned with pgroup: true (the reporter or an isolated
  # Mihomo): TERM its process group, wait up to TIMEOUT seconds for the child,
  # then KILL the group. The child is always reaped.
  module ProcessGroup
    POLL_SECONDS = 0.05

    module_function

    def terminate(pid, timeout)
      signal("TERM", pid)
      deadline = monotonic_now + timeout
      until monotonic_now >= deadline
        return if Process.waitpid2(pid, Process::WNOHANG)

        sleep POLL_SECONDS
      end
      signal("KILL", pid)
      Process.waitpid(pid)
    rescue Errno::ECHILD
      nil
    end

    def signal(name, pid)
      Process.kill(name, -pid)
    rescue Errno::ESRCH
      nil
    end

    def monotonic_now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
