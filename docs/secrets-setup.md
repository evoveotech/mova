# Secrets Setup Guide

## Overview

All secrets are stored as GitHub Actions encrypted secrets. No secrets are committed to the repository.

## Required Secrets

### For Aaradhya (`evoveotech/Aaradhya`)

| Secret | Description |
|---|---|
| `APPLE_DEVELOPER_TEAM_ID` | Apple Developer Team ID (`V64Y34CXW2`) |
| `APP_STORE_CONNECT_API_KEY_ID` | App Store Connect API Key ID |
| `APP_STORE_CONNECT_API_ISSUER_ID` | App Store Connect Issuer ID |
| `APP_STORE_CONNECT_API_KEY_CONTENT` | Full contents of `.p8` key file |

### For NOOP (`evoveotech/noop`)

| Secret | Description |
|---|---|
| `APPLE_DEVELOPER_TEAM_ID` | Apple Developer Team ID (`V64Y34CXW2`) |
| `APP_STORE_CONNECT_API_KEY_ID` | App Store Connect API Key ID |
| `APP_STORE_CONNECT_API_ISSUER_ID` | App Store Connect Issuer ID |
| `APP_STORE_CONNECT_API_KEY_CONTENT` | Full contents of `.p8` key file |

## Setting Secrets via CLI

```bash
# Aaradhya
gh secret set APPLE_DEVELOPER_TEAM_ID --repo evoveotech/Aaradhya --body "V64Y34CXW2"
gh secret set APP_STORE_CONNECT_API_KEY_ID --repo evoveotech/Aaradhya --body "<Key ID>"
gh secret set APP_STORE_CONNECT_API_ISSUER_ID --repo evoveotech/Aaradhya --body "<Issuer ID>"
gh secret set APP_STORE_CONNECT_API_KEY_CONTENT --repo evoveotech/Aaradhya --body "$(cat AuthKey_XXXXXX.p8)"

# NOOP
gh secret set APPLE_DEVELOPER_TEAM_ID --repo evoveotech/noop --body "V64Y34CXW2"
gh secret set APP_STORE_CONNECT_API_KEY_ID --repo evoveotech/noop --body "<Key ID>"
gh secret set APP_STORE_CONNECT_API_ISSUER_ID --repo evoveotech/noop --body "<Issuer ID>"
gh secret set APP_STORE_CONNECT_API_KEY_CONTENT --repo evoveotech/noop --body "$(cat AuthKey_XXXXXX.p8)"
```

## Creating an App Store Connect API Key

1. Go to https://appstoreconnect.apple.com → Users and Access → Keys
2. Click "+" to generate a new key
3. Name: `CI Build`
4. Access: **App Manager** (or Admin)
5. Download the `.p8` file (only available once)
6. Note the **Key ID** and **Issuer ID**

## Verifying Secrets

```bash
gh secret list --repo evoveotech/Aaradhya
gh secret list --repo evoveotech/noop
```

## Security Notes

- Never commit `.p8` files or tokens to any repository
- The `.p8` key content is encrypted at rest by GitHub
- During TestFlight upload, the key is written to `~/private_keys/` on the Mac mini and deleted after upload
- Rotate API keys annually
- Use separate API keys per repository if possible
