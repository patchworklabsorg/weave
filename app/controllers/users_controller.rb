# frozen_string_literal: true

# app/controllers/users_controller.rb
class UsersController < ApplicationController
  skip_before_action :authenticate_user!, only: [:new, :create, :username_conflict]

  before_action :set_scenario, only: [:new, :create]

  layout "sessions", only: [:new]
  def new
    redirect_to(root_path) and return if current_user

    @user = User.new
  end

  def create
    begin
      user_attrs = sanitized_user_params.merge(referral_params).slice(*@scenario.permitted_params)

      # Generate a random secure password for non-admin users
      # They will only use magic links to login
      random_password = User.generate_secure_password
      user_attrs[:password] = random_password
      user_attrs[:password_confirmation] = random_password

      @user = User.new(user_attrs)
      @user.signing_up = true
      @user.signup_scenario = @scenario.slug
    rescue ActiveRecord::RecordInvalid => e
      @user = e.record
      render :new, status: :unprocessable_content
      return
    end

    if @user.save
      # The visit started before the account, so Ahoy has it as anonymous. Its
      # UTM values say what brought this person here (User#signup_visit).
      ahoy.authenticate(@user)

      # Signing up does not sign anyone in. The member confirms the address
      # and signs in with this link, and it resumes a pending OAuth authorize
      # request. /email_confirmation needs a signed-in user, so it is no place
      # to wait.
      if @user.send_magic_link(requested_ip: request.remote_ip, return_to: session[:oauth_return_to])
        redirect_to login_path, notice: "Account created! We sent a sign-in link to #{@user.email}. Open it to confirm your email."
      else
        redirect_to login_path, alert: "Account created, but we could not send a sign-in link. Enter your email below to get one."
      end
    else
      # Check if this is a username conflict error
      if @user.errors[:base]&.any? { |message| message.include?("snafu") }
        redirect_to username_conflict_path
      else
        render :new, status: :unprocessable_content
      end
    end
  end

  def username_conflict
    render "errors/username_conflict", layout: false
  end

  def show
    @user = current_user
    @staff_accesses = @user.sensitive_data_accesses.recent_first.limit(10)
  end

  def sessions
    @user = current_user
    @sessions = @user.user_sessions.includes(:impersonated_by).order(created_at: :desc)
  end

  def edit
    @user = current_user
  end

  # Revoke a single session belonging to the current user, or mark an ended one
  # as not theirs.
  def destroy_session
    user_session = current_user.user_sessions.find_by_public_param(params[:id])

    if user_session.nil?
      redirect_to profile_sessions_path, alert: "Session not found."
      return
    end

    if user_session == current_user_session
      redirect_to profile_sessions_path, alert: "You cannot revoke your current session from here. Use Sign out instead."
      return
    end

    if user_session.ended?
      user_session.disown!
      redirect_to profile_sessions_path, notice: "The session was marked as not yours."
    else
      user_session.revoke!
      redirect_to profile_sessions_path, notice: "Session revoked."
    end
  end

  # Sign out of every session except the one making this request.
  def destroy_all_sessions
    current = current_user_session

    current_user.user_sessions.not_expired.where.not(id: current&.id).find_each do |user_session|
      user_session.revoke!
    end

    redirect_to profile_sessions_path, notice: "Signed out of all other sessions."
  end

  def update
    @user = current_user
    begin
      # Handle cropped image data if present
      if params[:user][:cropped_image_data].present?
        process_cropped_image(params[:user][:cropped_image_data])
      end

      # The email changes only through EmailAddressesController (a step-up) and
      # EmailChangeRequest (both addresses agree).
      sanitized = profile_address_params(sanitized_user_params.except(:cropped_image_data, :email))

      if @user.update(sanitized)
        redirect_to root_path, notice: "Account successfully updated!"
      else
        render :edit, status: :unprocessable_content
      end
    rescue ActiveRecord::RecordInvalid => e
      @user = e.record
      render :edit, status: :unprocessable_content
    end
  end


  private

  # The signup page: /signup, or /join/:slug. An old or mistyped join link
  # still leads to a signup form.
  def set_scenario
    scenario = params[:slug] ? OnboardingScenarios.find(params[:slug]) : OnboardingScenarios::Default
    return redirect_to(signup_path) if scenario.nil?

    @scenario = scenario.new
  end

  def sanitized_user_params
    permitted_params = params.require(:user).permit(:first_name, :last_name, :legal_first_name, :legal_last_name, :email, :pronouns, :phone_number, :birthday, :cropped_image_data, :billing_same_as_shipping,
                                                    shipping_address_attributes: Address::PARAMS + [:id],
                                                    billing_address_attributes: Address::PARAMS + [:id])

    # Simple sanitization: strip whitespace from string fields.
    # Keys are symbolized so the symbol-keyed lookups below (e.g. :birthday,
    # :email, :billing_same_as_shipping) resolve correctly.
    sanitized = {}
    permitted_params.each do |key, value|
      if value.is_a?(String)
        sanitized[key.to_sym] = value.strip
      else
        # Handle file uploads and other non-string parameters
        sanitized[key.to_sym] = value
      end
    end

    # Special handling for email - ensure it's properly formatted
    if sanitized[:email].present?
      sanitized[:email] = sanitized[:email].downcase.strip
    end

    # Prevent birthday changes if already set (only allow initial setting).
    # Once a birthday exists, ignore any submitted birthday value, including an
    # attempt to clear it.
    if @user&.birthday.present? && sanitized.key?(:birthday)
      sanitized.delete(:birthday)
    end

    sanitized
  end

  # The form always posts both addresses and the "same as shipping" flag, which
  # is not an attribute of the user.
  def profile_address_params(attributes)
    same_as_shipping = attributes.delete(:billing_same_as_shipping) == "1"

    # Addresses are optional, so an empty form for one that was never saved is not an error.
    %i[shipping billing].each do |kind|
      key = :"#{kind}_address_attributes"
      attributes.delete(key) if @user.public_send(:"#{kind}_address").nil? && blank_address?(attributes[key])
    end

    if same_as_shipping && attributes[:shipping_address_attributes].present? && attributes[:billing_address_attributes].blank?
      # With the id, Rails updates the saved billing address. Without it, Rails
      # deletes that address before it checks the new one.
      attributes[:billing_address_attributes] = attributes[:shipping_address_attributes].except(:id).merge(id: @user.billing_address&.id)
    end

    attributes
  end

  # Checkboxes always post a value, so they do not count.
  def blank_address?(address)
    address.blank? || address.except(:id, :residential, :supports_weekend_deliveries).values.all?(&:blank?)
  end

  # Asked only at signup, so update does not permit these.
  def referral_params
    params.require(:user).permit(:referral_source, :referral_source_detail).to_h.symbolize_keys.transform_values { |value| value.to_s.strip.presence }
  end

  def user_params
    params.require(:user).permit(:first_name, :last_name, :legal_first_name, :legal_last_name, :email, :pronouns, :password, :password_confirmation, :birthday,
                                 shipping_address_attributes: UserAddress::PARAMS + [:id],
                                 billing_address_attributes: UserAddress::PARAMS + [:id])
  end

end
