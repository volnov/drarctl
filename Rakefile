# frozen_string_literal: true

pwd = Rake.application.original_dir

# The version of the shard, as `src/drar/version.cr` writes it down. Read rather than
# repeated here, so `rake build` cannot stamp a build with a version the code
# does not claim.
def shard_version
  source = File.read("src/drar/version.cr")
  match = source.match(/VERSION = "([^"]*)"/)
  raise "Could not find VERSION in src/drar/version.cr" if match.nil?

  version = match[1]
  raise "VERSION in src/drar/version.cr is empty" if version.empty?

  version
end

def recorded_build(commit, dirty, tags, version)
  # A release is a clean tree sitting on the tag that says which version it is.
  # Anything else is a working build and says which commit it came from instead,
  # marked `-dirty` when the tree carries changes the commit does not.
  if dirty.empty? && tags.include?("v#{version}")
    ["", Time.now.strftime("%F")]
  else
    [dirty.empty? ? commit : "#{commit}-dirty", ""]
  end
end

# The `-D` flags for a build, one per stamp that was recorded.
#
# A stamp that came back empty is left out rather than passed as an empty
# `-Ddrar_commit=`/`-Ddrar_build_date=`: `version.cr` reads an absent flag as
# "nothing recorded", whereas an empty flag would record an empty string and
# still expand the same way, so the flag buys nothing and only obscures the
# command line.
def build_defines(commit_stamp, date_stamp)
  {
    drar_commit: commit_stamp,
    drar_build_date: date_stamp
  }.reject { |_name, stamp| stamp.empty? }
   .map { |name, stamp| "-D#{name}=#{stamp}" }
end

desc "Build the drarctl command line client into bin/drarctl, recording the commit, or the date when it is a release"
task :build do
  mkdir_p "bin"

  commit = `git rev-parse --short HEAD 2>/dev/null`.strip

  if commit.empty?
    sh "crystal build src/cli.cr -o bin/drarctl"
  else
    dirty = `git status --porcelain 2>/dev/null`.strip
    tags = `git tag --points-at HEAD 2>/dev/null`.split("\n").map(&:strip)
    commit_stamp, date_stamp = recorded_build(commit, dirty, tags, shard_version)

    command = ["crystal", "build", "--release", "--debug",
               *build_defines(commit_stamp, date_stamp),
               "src/cli.cr",
               "-o", "bin/drarctl"]
    sh command.join(" ")
  end
end

desc "Linting in :path folder"
task :lint do |_t, _args|
  sh "ameba --fix"
end

namespace :lint do
  desc "Check if there are static analyser problems exists"
  task :check do
    sh "ameba"
  end
end

desc "Format the sources in :path folder"
task fmt: [:docs] do |_t, args|
  args.with_defaults(path: pwd)
  sh "crystal tool format -e examples -e lib"
end

namespace :fmt do
  desc "Check if the code formatted in :path folder"
  task :check do
    sh "crystal tool format --check"
  end
end

# The library's sources: everything under `src/`, less the co-located tests,
# matched by the same `*_test.cr` suffix the test tasks use.
#
# `crystal docs` with no arguments compiles `src/**/*.cr`, the tests included.
# They document nothing — a test case carries no API — and cost the docs build
# the test dependencies in `lib/` and every test that fails to parse.
def library_sources
  FileList["src/**/*.cr"].reject { |path| path.end_with?("_test.cr") }
end

# Writes *path* as a Crystal file that requires each of *sources*, and yields.
#
# The sources reach `crystal docs` through `require` rather than as arguments,
# because a file named as an argument is read at its own place in the argument
# list instead of where another source requires it. A source compiled earlier
# then sees a constant that is not defined yet, and the build fails on code that
# compiles. `require` resolves each file when something asks for it, so the
# order of this list does not matter.
def docs_entry(path, sources)
  File.write(path, sources.map { |source| %(require "./#{source}"\n) }.join)

  yield path
ensure
  rm_f path
end

desc "Generate docs base on code. More information in https://crystal-lang.org/reference/1.14/syntax_and_semantics/documenting_code.html"
task :docs do
  sources = library_sources
  # Without this, an empty list would leave `crystal docs` to fall back on its
  # own default glob and document the tests after all.
  raise "No sources to document under src/" if sources.empty?

  docs_entry(".docs_entry.cr", sources) { |entry| sh "crystal docs #{entry}" }
end

task test: ["test:all"]
namespace :test do
  desc "Run tests"
  task :all, [:path] do |_t, args|
    args.with_defaults(path: pwd)
    option_list = ENV.fetch("TESTOPTS", "")
    option_list = "-- #{option_list}" if option_list.size > 0

    files = FileList["#{args.path}/**/*_test.cr"].reject { |f| f.include?("/lib/") }.join(" ")
    sh "crystal run --error-trace #{files} #{option_list} -- --verbose" if files.size > 0
  end

  desc "Run benchmarks"
  task :benchmark, [:path] do |_t, args|
    args.with_defaults(path: pwd)
    files = FileList["#{args.path}/**/*_benchmark.cr"].reject { |f| f.include?("/lib/") }.join(" ")
    sh "crystal run --release #{files}"
  end
end
