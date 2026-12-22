# frozen_string_literal: true

# Lockbox makes a new ciphertext on every assignment, also for the same value.
# A form or a Slack sync that sends the current values would then write the
# row, move updated_at (the OIDC updated_at claim) and add a PaperTrail version.
# This skips an assignment that changes nothing.
#
# Call it after has_encrypted and blind_index.
module UnchangedCiphertext
  extend ActiveSupport::Concern

  class_methods do
    def skip_unchanged_ciphertext(*names)
      prepend(Module.new do
        names.each do |name|
          define_method(:"#{name}=") do |value|
            super(value) unless self.class.type_for_attribute(name).cast(value) == public_send(name)
          end
        end
      end)
    end
  end
end
