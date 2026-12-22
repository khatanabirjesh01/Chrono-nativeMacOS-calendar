# Google Tasks OAuth 2.0 Setup Guide (Free, Personal Use)

Chrono connects directly to the official **Google Tasks REST API v1** using OAuth 2.0 for Desktop Applications with PKCE (`S256`) and an ephemeral local loopback callback on `127.0.0.1`. No paid server, backend, or subscription is required.

## Step 1: Create a Free Google Cloud Project

1. Open Google Cloud Console and sign in with your Google account.
2. Create a new project (for example, `Chrono Personal`). No billing account is required for personal Google Tasks API usage.

## Step 2: Enable the Google Tasks API

1. Navigate to **APIs & Services → Library**.
2. Search for **Google Tasks API** and click **Enable**.

## Step 3: Configure the OAuth Consent Screen

1. Navigate to **APIs & Services → OAuth consent screen** (or **Google Auth Platform → Branding / Audience**).
2. Choose **External** (or **Internal** for Google Workspace) and keep the publishing status in **Testing** — this is free and does not require app verification for personal use.
3. Under **Test users**, add every Google account email address you plan to connect to Chrono (for example, personal and secondary accounts).
4. Add the Google Tasks (`.../auth/tasks`) and OpenID profile/email (`.../auth/userinfo.email`, `.../auth/userinfo.profile`) scopes.

## Step 4: Create a Desktop OAuth 2.0 Client ID

1. Navigate to **APIs & Services → Credentials → Create Credentials → OAuth client ID**.
2. Select Application type: **Desktop app**.
3. Give it a name (e.g., `Chrono macOS`) and click **Create**.
4. Copy the generated **Client ID** (and **Client Secret**, which Google's desktop OAuth token endpoint may require alongside PKCE).

## Step 5: Connect Multiple Google Accounts in Chrono

1. Open Chrono → **Settings (`⌘,`) → Accounts**.
2. Paste your **Google Cloud OAuth Desktop Client ID** (and optional Client Secret) and click **Save Credentials**.
3. Click **Add Google Account…**. Chrono opens your default system browser to sign in and authorize access, listening on an ephemeral `127.0.0.1` loopback port for the OAuth callback.
4. Repeat **Add Google Account…** for each additional Google account. Each account's tokens are stored independently in your macOS Keychain under service `com.chrono.macos.google-tasks-oauth`.

## Known Google Tasks API Limitation

Google's official Tasks REST API v1 `due` field **only stores calendar dates** (`YYYY-MM-DDT00:00:00.000Z`) and discards time-of-day values. Chrono explicitly labels Google Tasks as date-only and displays them in the all-day strip and Reminders & Tasks view rather than fabricating due times.
