# Onboarding

How a person gets from a signup page to full Slack membership, and how to give one source (a program, an event) its own way in.

## The flow

1. The person signs up at `/signup`, or at a join page such as `/join/staff`. `users.signup_scenario` keeps the slug.
2. Weave invites them to the Slack as a guest. Every invite goes through `InviteToSlackJob`.
3. When they join, the bot sends the code of conduct (`OnboardingDialogue#start`).
4. When they accept, Slack makes them a full member, `JoinSlackChannelsJob` adds their channels, and the bot sends the first welcome message. "Next" sends the following one.

Nobody gets full Slack access before they accept the code of conduct. A scenario cannot change that.

A join page is public, so its slug is only what the person claimed. **It gives no role, no group and no app access.** An admin still grants roles.

## Add a scenario

1. Add a class in `app/services/onboarding_scenarios/` that inherits from `Base`, and give it a `slug`.
2. Add it to `OnboardingScenarios.all`.
3. Override what differs. `base.rb` documents each answer:

| Method | Decides |
| --- | --- |
| `label`, `headline`, `subtitle` | The badge and the texts on the signup page. The badge also shows on `/slack`. |
| `form_fields` | The extra fields: `:referral`, `:legal_name`, `:phone_number`. |
| `provision_slack?` | `false`: no automatic invite, and no redirect to `/slack`. The person can still ask for an invite there. |
| `guest_tier`, `starter_channels` | What the guest sees before the code of conduct. |
| `promotion_channels` | The channels a new full member joins. |
| `steps` | The welcome messages, in order. |
| `before_first_message`, `after_promotion` | Code to run at that moment. An error in it is logged and stops nothing. |

4. Put the texts in `config/locales/onboarding.en.yml`.

`spec/services/onboarding_scenarios_spec.rb` checks every scenario in the list for missing texts and unknown channels.

Channels are names from `SlackService::DEFAULT_CHANNELS`. Staging uses another workspace, so there every scenario gets the channels of `slack.default_channels` in the staging credentials.

When you remove a scenario, its members use the default. No data change is necessary.

## The welcome messages

`users.onboarding_step` is the last message the member got. It is nil for members who joined before the messages existed, so they get none. The "Next" button needs no Slack setup beyond the interactions URL that the code of conduct uses.
