---
icon: hero-device-phone-mobile-solid
---

# Apple Sign In Setup

[Apple Developer Portal](https://developer.apple.com/account/resources/identifiers/list)

## Apple Developer account

You need an [Apple Developer Account](https://developer.apple.com/programs/) ($99/year)

## Create an App ID

Go to [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list)

1. Click the "+" button to create a new identifier
2. Select "App IDs" and click Continue
3. Select "App" type and click Continue
4. Enter a description (e.g., "Gamend")
5. Enter a Bundle ID (e.g., com.yourcompany.gameserver)
6. Scroll down and check "Sign in with Apple"
7. Click Continue and Register

## Create a Service ID (Client ID)

Back in Certificates, Identifiers & Profiles:

1. Click "+" to create new identifier
2. Select "Services IDs" and click Continue
3. Enter description (e.g., "Gamend Web")
4. Enter identifier (e.g., com.yourcompany.gameserver.web) - This is your `GAMEND_OAUTH_APPLE_CLIENT_ID`
5. Check "Sign in with Apple"
6. Click "Configure" next to Sign in with Apple
7. Select your App ID as the Primary App ID
8. Add these domains and redirect URLs:
   ```text
   Domain:     example.com
   Return URL: https://example.com/auth/apple/callback
   ```
9. Click Save, then Continue, then Register

## Create a private key

In Certificates, Identifiers & Profiles, go to Keys:

1. Click "+" to create a new key
2. Enter a name (e.g., "Gamend Sign in with Apple Key")
3. Check "Sign in with Apple"
4. Click "Configure" next to Sign in with Apple
5. Select your App ID as the Primary App ID
6. Click Save, then Continue
7. Click Register
8. **Download the .p8 file** - you can only download this once!
9. Note the Key ID (e.g., ABC123XYZ) shown on the confirmation page

## Get your Team ID

Find your Team ID:

1. Go to [Membership Details](https://developer.apple.com/account/#/membership/)
2. Your Team ID is listed there (10 characters, e.g., A1B2C3D4E5)

## Configure environment variables

Set these environment variables:

```bash
GAMEND_OAUTH_APPLE_CLIENT_ID="com.yourcompany.gameserver.web"
GAMEND_OAUTH_APPLE_IOS_CLIENT_ID="com.yourcompany.gameserver.ios"
GAMEND_OAUTH_APPLE_TEAM_ID="A1B2C3D4E5"
GAMEND_OAUTH_APPLE_KEY_ID="ABC123XYZ"
GAMEND_OAUTH_APPLE_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----
MIGTAgEAMBMGByq...your key content...
-----END PRIVATE KEY-----"
```

The private key is the whole `.p8` file, in one quoted value. Where a value must fit on one line, write each line break as `\n`.

`GAMEND_OAUTH_APPLE_CLIENT_ID` (the Service ID) serves the website and
`POST /api/v1/auth/apple/callback`; `GAMEND_OAUTH_APPLE_IOS_CLIENT_ID` (the
app's Bundle ID) serves a native iOS sign-in, `POST /api/v1/auth/apple/ios/callback`.
A server missing the one a request needs answers `503 apple_not_configured`.

## Test Apple sign-in

After deploying with the secrets:

1. Go to your app's login page
2. Click "Log in with Apple"
3. Authorize the application with your Apple ID
4. You should be redirected back and logged in
