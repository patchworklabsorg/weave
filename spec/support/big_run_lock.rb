# frozen_string_literal: true

# One big spec run at a time on a developer's machine. Several agents that each ran the full suite at the same time
# once took the load to 614, and every run took an hour in place of minutes. A second big run waits for the first.
# A run of a few files never waits. The system drops the lock when the process ends, also after a crash.
# WEAVE_SPEC_LOCK=0 turns it off.
module BigRunLock
  FILES = 40
  PATH = "/tmp/weave-big-spec-run.lock"

  class << self
    attr_accessor :held

  end

  module_function

  def needed?(files, env: ENV)
    env["CI"].blank? && env["WEAVE_SPEC_LOCK"] != "0" && files.size >= FILES
  end

  # Returns the open file: the lock lasts as long as it does.
  def take(path: PATH, out: $stderr)
    file = File.open(path, File::RDWR | File::CREAT, 0o666)
    unless file.flock(File::LOCK_EX | File::LOCK_NB)
      out.puts "Another big spec run is at work (#{file.read.strip.presence || "no details"}). This one waits for it."
      file.flock(File::LOCK_EX)
    end
    file.rewind
    file.truncate(0)
    file.write("pid #{Process.pid}, #{Dir.pwd}")
    file.flush
    file
  end
end

RSpec.configure do |config|
  config.before(:suite) do
    BigRunLock.held = BigRunLock.take if BigRunLock.needed?(RSpec.configuration.files_to_run)
  end
end
