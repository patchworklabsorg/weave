# frozen_string_literal: true

# The keyboard shortcuts of the admin layout (admin and identity pages), and
# the strip that teaches them (shared/_keyboard_hints).
#
# A controller declares the shortcuts its pages have:
#
#   keyboard_hint :list, only: :index
#
# The strip shows until the person presses "Got it"; the names they saw are in
# User#seen_keyboard_hints. After that, ? opens it. The keys themselves are in
# app/javascript/controllers/keynav_controller.js.
module KeyboardHints
  extend ActiveSupport::Concern

  Hint = Data.define(:keys, :text)

  # A name is stored per person: rename one and everybody sees it again.
  HINTS = {
    list: Hint.new(%w[j k], "move through the list, then ↵ to open. From a search box, press ↓."),
    back: Hint.new(%w[b], "go back up a level"),
    command_bar: Hint.new(%w[⌘K], "jump to a page, or paste a Weave ID or any public ID")
  }.freeze

  included do
    class_attribute :keyboard_hint_rules, default: [], instance_accessor: false
    helper_method :keyboard_hints, :new_keyboard_hints?, :keyboard_back_path
  end

  class_methods do
    # The page has this shortcut. only: the actions, default all of them.
    def keyboard_hint(name, only: nil)
      HINTS.fetch(name)
      self.keyboard_hint_rules += [[name, only && Array(only).map(&:to_s)]]
    end
  end

  private

  # The hints of this page, as { name => Hint }.
  def keyboard_hints
    names = self.class.keyboard_hint_rules.filter_map { |name, only| name if only.nil? || only.include?(action_name) }
    names.delete(:back) if keyboard_back_path.nil?
    HINTS.select { |name, _| names.include?(name) } # in the order of HINTS
  end

  def new_keyboard_hints? = (keyboard_hints.keys.map(&:to_s) - current_user.seen_keyboard_hints).any?

  # Where a shortcut goes on this page. Only :back takes a path. Without a
  # call, b goes from a list to the home page, from a record to its section's
  # list, and from an edit page to its record. nil turns b off: use it on a
  # page that holds something the person can't get back.
  def set_keyboard_shortcut(name, path)
    raise ArgumentError, "#{name} takes no path" unless name == :back

    @keyboard_back_path = path
  end

  # No b on a page that a form submit rendered: it holds a value shown only
  # once (a new API key, a client secret) or a form with errors to fix.
  def keyboard_back_path
    return unless request.get? || request.head?
    return request.path.delete_suffix("/edit") if action_name == "edit"
    return @keyboard_back_path if defined?(@keyboard_back_path)

    path = helpers.admin_section_crumb&.path || helpers.admin_home_path
    path unless path == request.path
  end
end
