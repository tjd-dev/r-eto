# Set up Eto sign-in for Gmail and Slack

Register Eto once with each provider. People using the app then sign in from the sharing step in onboarding or from Settings → Connected Apps. Eto uses the official read-only integrations and stores OAuth credentials through its existing MCP authorization flow.

## Gmail

1. In [Google Cloud](https://console.cloud.google.com/apis/enableflow?apiid=gmail.googleapis.com,gmailmcp.googleapis.com), enable the Gmail API and Gmail MCP API in the Eto project.
2. In Google Auth Platform, set up Branding and Audience. For distribution outside one organization, select External and add the testers while the project is in testing.
3. In Data Access, add only `https://www.googleapis.com/auth/gmail.readonly`.
4. Under [Clients](https://console.cloud.google.com/auth/clients), create an iOS client for `dev.tjd.eto`. Select **Use this client for an AI-powered agent**. Copy the client ID ending in `.apps.googleusercontent.com`.
5. Before public release, complete applicable [Google verification for restricted scopes](https://developers.google.com/identity/protocols/oauth2/production-readiness/restricted-scope-verification). Review how the app shares email with the selected AI provider.

The [Gmail MCP server](https://developers.google.com/workspace/gmail/api/guides/configure-mcp-server) is at `https://gmailmcp.googleapis.com/mcp/v1`. Eto derives the callback scheme from the client ID.

## Slack

1. In [Your Apps](https://api.slack.com/apps), select **Create New App → From a manifest**, choose your test workspace and paste [Eto’s Slack manifest](slack-app-manifest.json) into the JSON tab. Review the settings below before creating the app. Keep it internal for testing. The [official Slack MCP server](https://docs.slack.dev/ai/slack-mcp-server/) at `https://mcp.slack.com/mcp` requires a registered app. Distribution to other workspaces requires Marketplace approval. Unlisted apps are ineligible.
2. The manifest enables [PKCE](https://docs.slack.dev/authentication/using-pkce/) for this dedicated public client. This setting is permanent without Slack support. The registered callback must match `http://localhost:54546/callback` exactly.
3. The manifest requests these **User Token Scopes** for search and conversation history. No bot scopes are needed.

   ```text
   search:read.public  search:read.private  search:read.im  search:read.mpim
   channels:history    groups:history       im:history      mpim:history
   ```

4. Under Basic Information → App Credentials copy the numeric **Client ID** with a dot. Obtain workspace admin approval if required.

## Build and check

Set these public values in the release build configuration or CI. For local testing place them in `src/ios/Configs/ProviderCustomization.local.xcconfig`, which the project includes automatically.

```xcconfig
ETO_GMAIL_CLIENT_ID = 123-example.apps.googleusercontent.com
ETO_GMAIL_CALLBACK_SCHEME = com.googleusercontent.apps.123-example
ETO_SLACK_CLIENT_ID = 123.456
```

Use the public client IDs and the Google plist’s `REVERSED_CLIENT_ID` for the callback scheme. Keep client secrets and tokens out of the app and repository. Use a build with the registered bundle ID. Sign in to each service with a test account, confirm read-only consent, then open Connection Details and check available tools. Ask Eto to find a test message, relaunch and confirm the connection still works. Disconnect and verify that the service requires sign-in again.
