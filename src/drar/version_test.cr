require "minitest/autorun"

require "./version"

# :nodoc:
class VersionTest < Minitest::Test
  def test_the_user_agent_names_the_version_and_the_platform
    assert_equal "drarctl/v#{Drar::VERSION} (#{Drar::PLATFORM})", Drar.user_agent
  end

  def test_the_user_agent_is_go_style
    assert_match /\Adrarctl\/v\d+\.\d+\.\d+ \([a-z0-9]+\/[a-z0-9]+\)\z/, Drar.user_agent
  end

  def test_the_platform_is_the_os_and_the_architecture
    assert_equal "#{Drar::OS}/#{Drar::ARCH}", Drar::PLATFORM
    refute_equal "unknown", Drar::OS
    refute_equal "unknown", Drar::ARCH
  end
end
