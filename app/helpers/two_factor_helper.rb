# frozen_string_literal: true

module TwoFactorHelper
  # Black on white in both themes, with a quiet zone: scanners need both.
  def totp_qr_code(totp)
    svg = RQRCode::QRCode.new(totp.provisioning_uri, level: :m).as_svg(
      viewbox: true, use_path: true, module_size: 6, offset: 24, fill: "fff", color: "000",
      svg_attributes: { role: "img", "aria-label": "QR code for your authenticator app", class: "rounded-lg" }
    )
    svg.html_safe # rubocop:disable Rails/OutputSafety -- made here, and the text is encoded in the squares
  end
end
