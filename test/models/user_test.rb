# frozen_string_literal: true

require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "birthday is optional" do
    user = User.new(
      first_name: "Jane",
      last_name: "Doe",
      email: "jane@example.com",
      password: "Password123!"
    )

    assert_nil user.birthday
    assert user.valid?
  end

  test "in_slack_workspace? is true when a slack_id is set, even without an invite" do
    user = User.new(slack_id: "U09E8DF4QBA")

    assert user.in_slack_workspace?
    assert_nil user.slack_invited_at
  end

  test "in_slack_workspace? is false without a slack_id" do
    user = User.new(slack_invited_at: Time.current)

    assert_not user.in_slack_workspace?
  end

  test "slack_member? needs full membership, not only a slack_id" do
    assert_not User.new(slack_id: "U09E8DF4QBA").slack_member?
    assert User.new(slack_id: "U09E8DF4QBA", slack_membership: "member").slack_member?
  end

end
