# frozen_string_literal: true

# What an app may put in a monthly report (see MonthlyReports). The app sends
# plain text in blocks, never HTML, and Weave draws them in its own layout. So
# an app can't change what an email from Patchwork Labs looks like, and a link
# can go only to the app itself.
#
#   { "type" => "heading", "text" => "..." }
#   { "type" => "text",    "text" => "..." }                  line breaks are kept
#   { "type" => "quote",   "text" => "...", "by" => "..." }   words of the team
#   { "type" => "facts",   "items" => [{ "label" => "...", "value" => "..." }] }
#   { "type" => "list",    "items" => ["..."] }
#   { "type" => "link",    "text" => "...", "url" => "https://..." }
class ReportContent
  MAX_BLOCKS = 300
  MAX_ITEMS = 100
  MAX_TEXT = 6_000
  MAX_SUBJECT = 150
  MAX_PDF_BYTES = 2.megabytes

  attr_reader :errors

  def initialize(application:, subject:, blocks:, pdf: nil)
    @application = application
    @subject = subject
    @blocks = blocks
    @pdf = pdf
    @errors = []
  end

  # Only the known fields, ready to store. nil when something is wrong (see
  # errors).
  def to_h
    @errors = []
    subject = line(@subject, "subject", max: MAX_SUBJECT)
    blocks = clean_blocks
    pdf = clean_pdf
    { "subject" => subject, "blocks" => blocks, "pdf" => pdf }.compact if errors.empty?
  end

  private

  def clean_blocks
    unless @blocks.is_a?(Array) && @blocks.any? && @blocks.size <= MAX_BLOCKS
      errors << "blocks must be a list of 1 to #{MAX_BLOCKS}"
      return []
    end
    @blocks.each_with_index.map { |block, index| clean_block(block, "blocks[#{index}]") }
  end

  def clean_block(block, at)
    return refuse("#{at} must be an object") unless block.is_a?(Hash)

    case block["type"]
    when "heading" then { "type" => "heading", "text" => line(block["text"], at) }
    when "text" then { "type" => "text", "text" => text(block["text"], at) }
    when "quote" then { "type" => "quote", "text" => text(block["text"], at), "by" => (line(block["by"], at) if block["by"].present?) }.compact
    when "facts" then { "type" => "facts", "items" => items(block, at) { |item| fact(item, at) } }
    when "list" then { "type" => "list", "items" => items(block, at) { |item| text(item, at) } }
    when "link" then { "type" => "link", "text" => line(block["text"], at), "url" => url(block["url"], at) }
    else
      refuse("#{at} has an unknown type")
    end
  end

  def items(block, at, &)
    list = block["items"]
    return refuse("#{at}.items must be a list of 1 to #{MAX_ITEMS}") unless list.is_a?(Array) && list.any? && list.size <= MAX_ITEMS

    list.map(&)
  end

  def fact(item, at)
    return refuse("#{at}.items must have a label and a value") unless item.is_a?(Hash)

    { "label" => line(item["label"], at), "value" => line(item["value"], at, max: 500) }
  end

  def line(value, at, max: 300) = text(value, at, max:)&.squish

  def text(value, at, max: MAX_TEXT)
    return refuse("#{at} needs text of at most #{max} characters") unless value.is_a?(String) && value.strip.present? && value.length <= max

    value.strip
  end

  # The hosts of the app's own redirect URIs.
  def url(value, at)
    uri = URI.parse(value.to_s)
    return uri.to_s if uri.is_a?(URI::HTTP) && uri.userinfo.nil? && app_origins.include?([uri.scheme, uri.host, uri.port])

    refuse("#{at}.url must be a page of the app")
  rescue URI::InvalidURIError
    refuse("#{at}.url is not a URL")
  end

  def app_origins
    @app_origins ||= @application.redirect_uri.to_s.split.filter_map do |redirect|
      uri = URI.parse(redirect)
      [uri.scheme, uri.host, uri.port] if uri.is_a?(URI::HTTP)
    rescue URI::InvalidURIError
      nil
    end
  end

  def clean_pdf
    return if @pdf.nil?
    return refuse("pdf must have a name and data") unless @pdf.is_a?(Hash)

    name = @pdf["name"].to_s
    return refuse("pdf.name must be a file name that ends in .pdf") unless name.match?(/\A[A-Za-z0-9][A-Za-z0-9 _.-]{0,100}\.pdf\z/)

    bytes = Base64.strict_decode64(@pdf["data"].to_s)
    return refuse("pdf.data must be a PDF of at most #{MAX_PDF_BYTES / 1.megabyte} MB") unless bytes.start_with?("%PDF-") && bytes.bytesize <= MAX_PDF_BYTES

    { "name" => name, "data" => @pdf["data"] }
  rescue ArgumentError
    refuse("pdf.data must be base64")
  end

  def refuse(message)
    errors << message
    nil
  end

end
