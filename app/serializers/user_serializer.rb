# frozen_string_literal: true

class UserSerializer
  def initialize(user, options = {})
    @user = user
    @options = options
  end

  def as_json
    base_attributes.tap do |json|
      json[:sessions] = session_attributes if @options[:include_sessions]
    end
  end

  private

  # The legal name is deliberately left out. It is only for places that need
  # it by law, and exposing it here could deadname someone.
  def base_attributes
    {
      id: @user.p_id,
      p_id: @user.p_id,
      email: @user.email,
      first_name: @user.first_name,
      last_name: @user.last_name,
      phone_number: @user.phone_number,
      full_name: @user.full_name,
      pronouns: @user.pronouns,
      initials: @user.initials,
      username: @user.username,
      role: @user.role,
      status: @user.status,
      email_verified: @user.email_verified?,
      slack_id: @user.slack_id,
      slack_member: @user.slack_member?,
      created_at: @user.created_at,
      updated_at: @user.updated_at
    }
  end

  def session_attributes
    @user.user_sessions.recent.limit(5).map do |session|
      SessionSerializer.new(session).as_json
    end
  end

  class << self
    def render(user, options = {})
      new(user, options).as_json
    end

  end

end
