# frozen_string_literal: true

# The lowest argon2id cost, in specs only. With the real cost, the hashes of
# emails and session tokens were two thirds of the time of some spec files.
# Production keeps the default of the gem: nothing in app/ or config/ sets it.
BlindIndex.default_options = BlindIndex.default_options.merge(cost: { t: 3, m: 3 })
