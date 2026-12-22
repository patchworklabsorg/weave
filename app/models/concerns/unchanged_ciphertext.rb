# frozen_string_literal: true

# Lockbox makes a new ciphertext on every assignment, also for the same value.
# A form or a Slack sync that sends the current values would then write the
# row, move updated_at (the OIDC updated_at claim) and add a PaperTrail version.
# This skips an assignment that changes nothing.
#
# Lockbox itself assigns the current object again to encrypt a value that
# changed in place or through self[name]=, so the same object always goes
# through.
#
# Call it after has_encrypted and blind_index.
module UnchangedCiphertext
  extend ActiveSupport::Concern

  class_methods do
    def skip_unchanged_ciphertext(*names)
      prepend(Module.new do
        names.each do |name|
          define_method(:"#{name}=") do |value|
            current = begin
              public_send(name)
            rescue Lockbox::DecryptionError
              nil # A new value can still replace one that Weave can't read.
            end
            super(value) if value.equal?(current) || self.class.type_for_attribute(name).cast(value) != current
          end
        end
      end)
    end
  end
end
