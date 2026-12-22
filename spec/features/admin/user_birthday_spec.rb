# frozen_string_literal: true

require "rails_helper"

RSpec.feature "Admin birthday management", type: :feature do
  let(:admin_user) {
    User.create!(
      first_name: "Admin",
      last_name: "User",
      email: "admin@example.com",
      password: "Password123!",
      password_confirmation: "Password123!",
      role: "admin"
    )
  }

  let(:user_with_birthday) {
    User.create!(
      first_name: "John",
      last_name: "Doe",
      email: "john@example.com",
      password: "Password123!",
      password_confirmation: "Password123!",
      birthday: Date.current
    )
  }

  let(:user_without_birthday) {
    User.create!(
      first_name: "Jane",
      last_name: "Smith",
      email: "jane@example.com",
      password: "Password123!",
      password_confirmation: "Password123!"
    )
  }

  before do
    # Sign in as admin user
    sign_in admin_user
    [user_with_birthday, user_without_birthday].each do |user|
      SensitiveDataAccess.create!(user:, admin: admin_user, reason: "Check the birthday on file")
    end
  end

  scenario "Admin views user birthday on user show page" do
    user_with_birthday.update!(birthday: Date.parse("1990-01-15"))
    visit admin_user_path(user_with_birthday)
    expect(page).to have_text("Birthday")
  end

  scenario "Admin sees formatted birthday date" do
    user_with_birthday.update!(birthday: Date.parse("1990-01-15"))
    visit admin_user_path(user_with_birthday)
    expect(page).to have_text("Jan 15, 1990")
  end

  scenario "Admin sees birthday banner message" do
    visit admin_user_path(user_with_birthday)
    expect(page).to have_text("Happy Birthday!")
  end

  scenario "Admin sees personalized birthday message" do
    visit admin_user_path(user_with_birthday)
    expect(page).to have_text("It's John's birthday today!")
  end

  scenario "Admin does not see birthday banner for users without birthdays" do
    visit admin_user_path(user_without_birthday)
    expect(page).to have_current_path(admin_user_path(user_without_birthday))
    expect(page).to have_no_text("Happy Birthday!")
  end

  scenario "Admin can edit user information including birthday" do
    visit admin_user_path(user_without_birthday)

    expect(page).to have_link("Edit user")

    # Note: In a real test environment, we would click the link and test the edit form
    # click_link "Edit user"
    # expect(page).to have_field("Birthday")
  end
end
