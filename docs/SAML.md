# SAML

Weave can sign members in to an app that accepts only SAML 2.0. Weave is the identity provider (IdP) and the app is a service provider (SP). The design, with its reasons, is in [designs/saml-idp.md](designs/saml-idp.md).

## What a SAML app is

A SAML app is an `oauth_applications` row with a `saml_service_providers` row (`SamlServiceProvider`). So the access policy, access grants, roles, access requests and the launcher work the same as for an OAuth app, and `AppAccess` makes the same decision for both.

No OAuth endpoint works for a SAML app: Doorkeeper refuses every grant, and introspection and revocation answer 403. The row has a client secret that Weave never shows.

| Field | What it is |
|---|---|
| `entity_id` | The name of the app in SAML. It must equal the issuer of the app's requests. |
| `acs_url` | The only URL that Weave posts a response to. HTTPS outside development. |
| `attribute_keys` | The attributes that the app gets (below). |
| `enabled` | Weave refuses every sign-in when this is off. |

## Add an app

You must be a superadmin, and the `saml_idp` flag must be on for you.

1. Go to **OAuth applications**, then **New OAuth app**, then the **SAML** tab.
2. Upload or paste the app's metadata to fill in the entity ID and the ACS URL, or type them. Weave makes no network request and saves nothing until you create the app.
3. Select only the attributes that the app needs.
4. Create the app. It starts restricted, so add an access grant, or open it to everyone.

Only a superadmin can change the SAML fields. A changed ACS URL sends signed member data to that URL, with no consent screen. The flag does not hide the settings of an app that exists, so a superadmin can always turn the app off.

## Connect the app to Weave

Give the app the metadata URL. If it can't read a URL, give it the values.

| Setting | Value in production |
|---|---|
| Metadata URL | `https://weave.patchworklabs.org/saml/metadata` |
| IdP entity ID | `https://weave.patchworklabs.org/saml/metadata` |
| Sign-on URL (HTTP-POST and HTTP-Redirect) | `https://weave.patchworklabs.org/saml/sso` |
| NameID format | `urn:oasis:names:tc:SAML:2.0:nameid-format:persistent` |
| Signature | RSA-SHA256 on the response and on the assertion |

The NameID is the Weave ID, the same value as the OIDC `sub`. It does not change when the member changes their email address. Weave always sends this format, also when a request asks for a different one.

The metadata answers 503 until a signing key is configured.

## Attributes

The app always gets the Weave ID as the NameID. It gets the attributes below only when they are selected, and never an attribute without a value. Apps store the names, so do not change a name.

| Key | Name | Value |
|---|---|---|
| `email` | `urn:oid:0.9.2342.19200300.100.1.3` | The primary address when the member confirmed it, or the address on the app's email domains |
| `given_name` | `urn:oid:2.5.4.42` | First name |
| `family_name` | `urn:oid:2.5.4.4` | Last name |
| `name` | `urn:oid:2.16.840.1.113730.3.1.241` | Full name |
| `weave_id` | `urn:patchworklabs:weave:attribute:weave_id` | The Weave ID |
| `groups` | `urn:patchworklabs:weave:attribute:groups` | One value for each of the member's groups that is linked to the app |
| `roles` | `urn:patchworklabs:weave:attribute:roles` | One value for each role the member has in the app |
| `patches` | `urn:patchworklabs:weave:attribute:patches` | One value for each patch role, as `<patch slug>=<role key>` |

## Signing key

Weave signs with the key pair in encrypted credentials (`SamlSigningKey` in `config/initializers/saml_idp.rb`). Production and staging each need their own pair:

```sh
openssl req -x509 -newkey rsa:2048 -sha256 -days 1095 -nodes \
  -keyout saml-key.pem -out saml-cert.pem -subj "/CN=weave.patchworklabs.org SAML"
bin/rails credentials:edit --environment production   # or staging
```

```yaml
saml:
  signing_key: |
    -----BEGIN PRIVATE KEY-----
    ...
  certificate: |
    -----BEGIN CERTIFICATE-----
    ...
```

Delete both files after you save the credentials. Weave reads the pair on the first signature, so deploy to use it.

### Rotate the certificate

Each app stores Weave's certificate. If Weave signs with a new key before an app has the new certificate, the app refuses every sign-in. So a rotation takes two deploys. `SamlCertificateExpiryJob` emails the owners 60 and 14 days before a certificate expires.

```mermaid
sequenceDiagram
  participant O as Owner
  participant W as Weave
  participant A as SAML apps
  O->>W: Add next_signing_key and next_certificate, deploy
  W-->>A: Metadata lists both certificates
  O->>A: Ask each app owner to add the new certificate
  Note over W,A: Weave still signs with the old key
  O->>W: Move the next pair to signing_key and certificate, deploy
  W-->>A: Responses signed with the new key
```

The list of apps is at `/admin/oauth_applications?protocol=saml`. Do the second deploy only after every app has the new certificate.
