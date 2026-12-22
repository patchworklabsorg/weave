# frozen_string_literal: true

module Saml
  # Parses XML that comes from outside Weave: no network, no entity
  # substitution, and no document type at all, so there is nothing to expand.
  module StrictXml
    # The document, or nil when the XML is malformed or has a document type.
    def self.parse(xml)
      document = Nokogiri::XML(xml) { |config| config.strict.nonet }
      document if document.root && document.internal_subset.nil?
    rescue Nokogiri::XML::SyntaxError
      nil
    end

  end
end
