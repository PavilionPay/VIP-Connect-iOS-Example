# VIP Connect SDK Integration for iOS

This repository contains a sample application that demonstrates integration and use of the VIP Connect SDK for iOS.

More instructions about the VIP Connect SDK can be found in our [main documentation](https://developer.vippreferred.com/).

## Integration Requirements

To interact with the VIP Connect services, first setup an [operator](https://developer.vippreferred.com/Onboarding/operator-setup) with Pavilion Payments.
This will allow you to create an [authentication token](https://developer.vippreferred.com/Onboarding/generate-jwt) for use with the Pavilion APIs
to [create a patron session](https://developer.vippreferred.com/Resources/API%20Library/patron-session-existing) for your customer. 

After getting a session id, [launch the VIP SDK web component via URL](https://developer.vippreferred.com/Guides/invoke-web-component) inside
an [`ASWebAuthenticationSession`](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession). The `SessionSetupViewController`
class in this demo app demonstrates a simple way to do this.

The sample runs the `ASWebAuthenticationSession` in private (incognito) mode by setting
[`prefersEphemeralWebBrowserSession`](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession/prefersephemeralwebbrowsersession)
to `true`. The session shares no cookies or website data with Safari or with earlier sessions, and iOS does not show its
"Wants to Use ... to Sign In" prompt before each transaction.

VIP Connect uses [Finicity Connect WebSDK](https://developer.mastercard.com/open-finance-us/documentation/connect/integrating/sdk/web-sdk/sdk/) or [Plaid Hosted Link](https://plaid.com/docs/link/hosted-link/) to securely connect your customer's bank accounts with VIP Connect; launching
the VIP Connect SDK inside an `ASWebAuthenticationSession` (in private mode, as described above) is necessary to provide the best experience to your customers. 

### WebViews are not supported

Do not host VIP Connect in an embedded WebView (`WKWebView`). It is not supported for native iOS apps. When a patron adds a bank account, they sign
in at their bank through OAuth, and that sign-in must not run inside an embedded WebView:

- **Finicity (Mastercard Data Connect):** Mastercard's [integration guide](https://developer.mastercard.com/open-finance-us/documentation/connect/integrating/non-sdk/non-sdk-ios/) says the bank's OAuth session must open in a secure container
  "as we don't support WebViews for OAuth process".
- **Plaid:** Plaid's [WebView page](https://plaid.com/docs/link/webview/) says "Using webviews to present Link is deprecated", and its
  [changelog](https://plaid.com/docs/changelog/) says WebView-based integrations are no longer allowed for new Plaid customers (April 2025).
- **Banks restrict it.** Both providers name Chase as a bank that restricts sign-in from WebViews.

An `ASWebAuthenticationSession` is a secure browser session, not an embedded WebView, so bank sign-in works in it.

## Returning to the app from VIP Connect

Upon completion or cancellation, VIP Connect will navigate to the address at the `returnURL` param passed during [session creation](https://developer.vippreferred.com/Resources/API%20Library/patron-session-existing).
The sample app uses `closevip://done` as an example `returnURL`, which your app may use or modify as needed. 

The scheme of the `returnURL` must be the same in both of these places. If they differ, the session will not close by itself.

| Place | In the sample |
|---|---|
| The `returnURL` field of the create-session request | `returnURL: "closevip://done"` in `OperatorServer.swift` |
| The scheme given to the session | `callbackURLScheme: "closevip"` in `SessionSetupViewController.swift` |

A custom scheme used with `ASWebAuthenticationSession` needs no URL type in `Info.plist` and no entitlement.

**Your app also needs a Universal Link.** A patron can link an account at any bank, and some banks sign the patron in through the bank's
own app. Your app has to be able to bring the patron back from that app, which takes a Universal Link: see
[Returning from the patron's bank app](#returning-from-the-patrons-bank-app).

## Returning from the patron's bank app

Pavilion connects bank accounts through one of two providers, Finicity or Plaid. Your operator is configured for one of them, and your app
does not need to know which. Each provider has its own parameter for the link that returns the patron from their bank's app:

| Your operator uses | Parameter |
|---|---|
| Finicity | `finicityRedirectUrl` |
| Plaid | `plaidRedirectUrl` |

Pass the same Universal Link in both. VIP Connect uses the one that matches your operator and ignores the other, so the same build works
whichever provider your operator is on, and keeps working if that changes.

When a patron adds a bank account, the bank signs them in. Where that happens depends on the patron's phone, not on your app:

| Patron's situation | What happens | What your app needs |
|---|---|---|
| The bank signs in on a web page (the bank has no app, or its app is not installed) | Sign-in happens inside the same browser session. The patron never leaves your app | Nothing more. The sample works as it is |
| The bank's app is installed and the bank uses it for sign-in | iOS switches to the bank's app. After the patron approves, something has to bring them back to your app | A Universal Link that your app claims, passed to VIP Connect in both parameters |

Without the link, the second case does not fail, but the patron is left in the bank's app after approving. The bank account is still linked,
and VIP Connect carries on when the patron switches back to your app by hand. With the link, the bank's app returns them to your app
automatically.

You cannot choose to support only the first case: any patron whose bank has its own app can be in the second.

### Configure your app

The sample includes the link, but it has to be on a domain you control, claimed by your app. Three values must match each other. They are
all in `Config/App.xcconfig`, where the sample has placeholders:

| Setting | Example | What it is |
|---|---|---|
| `PRODUCT_BUNDLE_IDENTIFIER` | `com.yourcompany.yourapp` | Your app's bundle ID |
| `DEVELOPMENT_TEAM` | `ABCDE12345` | Your Apple Team ID. With the bundle ID it makes your app ID, `ABCDE12345.com.yourcompany.yourapp` |
| `VIP_BANK_RETURN_HOST` and `VIP_BANK_RETURN_PATH` | `www.yourdomain.com` and `/vip-connect/bank-return` | Your bank-return link, `https://www.yourdomain.com/vip-connect/bank-return`. The page does not need to exist |

Put your values in `Config/App.xcconfig`, or copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` (ignored by git) and put them
there. The project uses them for:

- **The bundle ID and team** used to sign the app.
- **The Associated Domains entitlement**, `applinks:<VIP_BANK_RETURN_HOST>`, in `VIPConnectDemo.entitlements`.
- **`finicityRedirectUrl` and `plaidRedirectUrl`**, added to the VIP Connect url in `OperatorServer.swift` (`createPatronSessionUrl`).

Then register the link:

1. **List your app in your domain's association file.** Serve `https://<VIP_BANK_RETURN_HOST>/.well-known/apple-app-site-association` over
   https, with no redirects, as JSON:

   ```json
   {
     "applinks": {
       "details": [
         {
           "appIDs": ["ABCDE12345.com.yourcompany.yourapp"],
           "components": [{ "/": "/vip-connect/*" }]
         }
       ]
     }
   }
   ```

   See Apple's [Supporting associated domains](https://developer.apple.com/documentation/xcode/supporting-associated-domains).
2. **Turn on Associated Domains** for your app ID in your Apple Developer account. With automatic signing, Xcode does this when it signs the app.
3. **Give the link to your Pavilion Payments representative.** Plaid only accepts links that have been registered with it, and Pavilion does
   that registration. Finicity needs no registration.

Things to know:

- **With Finicity, your app needs no code to handle the link.** When the bank's app opens it, iOS brings your app to the front and the
  `ASWebAuthenticationSession` is still open where the patron left it. Do not close or restart the session when the link arrives.
- **With Plaid, check the [main documentation](https://developer.vippreferred.com/Guides/native-integration-ios)** for what your app does when
  the link arrives.
- **Use a link that only one app claims.** If two installed apps claim the same path on the same domain, iOS opens only one of them, and it may
  not be yours. This includes your own test and production builds: give each its own path.

## How a session ends

Your app is told one of two things: the `returnURL` was reached, or the patron closed the browser session. Neither one tells you whether a
transaction was made.

| What the patron does | What VIP Connect does | What your app receives |
|---|---|---|
| Completes the transaction | Navigates to your `returnURL` | The completion handler is called with the url |
| Taps **Cancel Deposit**, then **Yes** | Shows a "Logged Out" page with a **Continue** button, and stays there | Nothing yet |
| Then taps **Continue** | Navigates to the same `returnURL` | The same call as a completed transaction |
| Closes the session (**Cancel**) | Nothing | The completion handler is called with the error `canceledLogin` |

- **Reaching the `returnURL` means the session ended, not that money moved.** A cancelled deposit followed by **Continue** looks the same as a
  completed one, which is why the sample says "session ended".
- **A closed session can still have a completed transaction**, if the patron closed it after finishing instead of waiting for the return.
- **Confirm the outcome on your server** before you update a balance or show a success message. Please contact your Pavilion Payments
  representative for the right way to do this for your integration.


## Running the sample app

The sample launches the VIP Connect flow as a demonstration. It uses fixed test data to create a real session on your operator, so it needs your
operator's values before it can run.

### What you need

- A Mac with Xcode, and an iPhone or an iOS simulator running iOS 16.4 or later.
- An Apple developer account, if you run on an iPhone.
- From [operator setup](https://developer.vippreferred.com/Onboarding/operator-setup): your operator's **JWT Secret** and **JWT Issuer**,
  for the `cert` test environment, where operators test. Please contact your Pavilion Payments representative if you need help
  obtaining these values.
- A test patron that exists for your operator, or the **New patron** switch (see [The test patron](#the-test-patron)).

### Steps

1. Clone this repository and open `VIPConnectDemo.xcodeproj` in Xcode.
2. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and fill in `VIP_SECRET` and `VIP_ISSUER`. `VIP_ENVIRONMENT`
   is already set to `cert`. Git ignores `Config/Local.xcconfig`, so your values are never committed:

   | Setting | Value |
   |---|---|
   | `VIP_SECRET` | Your operator's JWT Secret, exactly as provided (a Base64 string) |
   | `VIP_ISSUER` | Your operator's JWT Issuer |
   | `VIP_ENVIRONMENT` | `cert` (already set). The app calls `https://<VIP_ENVIRONMENT>.api-gaming.paviliononline.io/sdk` |

   An xcconfig file treats `//` as the start of a comment. If your Secret contains `//`, write each one as `/$()/`.
3. To run on an iPhone, set your own bundle ID, team and bank-return link, as in [Configure your app](#configure-your-app). A simulator runs
   with the placeholders, but has no bank apps, so it cannot test a return from a bank's app.
4. If you are not using the built-in test patron, replace its values in `OperatorServer.swift` (see [The test patron](#the-test-patron)).
5. Choose the `iGamingDemo` scheme and your iPhone or simulator, then run the app.
6. On the home screen, tap **Launch VIP Connect SDK**. VIP Connect opens in an `ASWebAuthenticationSession` running in private (incognito)
   mode, so iOS does not ask for permission to sign in.
7. Complete or cancel the transaction in VIP Connect. When VIP Connect navigates to `closevip://done`, the session closes by itself and you are
   back in the sample app, which prints "VIP Connect session ended" to the Xcode console. VIP Connect uses the same `returnURL` after a finished
   transaction and after a cancelled one, so this does not by itself mean a transaction was made.

### If it doesn't start

| What you see | Cause |
|---|---|
| "Build Environment variables not set" | `VIP_SECRET`, `VIP_ISSUER` or `VIP_ENVIRONMENT` is empty. Check `Config/Local.xcconfig`, then rebuild |
| "Operator token invalid" | The API rejected the operator token (HTTP 401 or 403). Check `VIP_SECRET`, `VIP_ISSUER` and `VIP_ENVIRONMENT` |
| "Session could not be created" | The API rejected the request for another reason. The Xcode console shows the HTTP status and the API's response. With **Existing patron**, check that the test patron exists for your operator |
| "No enrolled patron was found for that test SSN" | The account lookup found no patron for that SSN for your operator in this environment. Check the SSN, and that it was issued for this environment |
| "VIP_SECRET is not a valid Base64 string" | The Secret was mistyped, or it contains `//` and was cut short there. Write each `//` as `/$()/` |
| After approving in the bank's app, the patron stays in the bank's app | The Universal Link is not working: check the three values in `Config/App.xcconfig` match your association file, and that it is served at `/.well-known/apple-app-site-association` |

### The test patron

The switch above the launch button picks the patron for the next session:

- **Existing patron** (the default): a patron who is already enrolled. Leave **Test SSN** empty to use the built-in test patron (below), or
  enter a test SSN that Pavilion gave you for a patron pre-loaded in the test environment. The sample finds that patron with an
  [account lookup](https://developer.vippreferred.com/Resources/API%20Library/account-lookup) (`IdType` `SS`) and creates the session with the
  VIP card number and date of birth it returns. The field is masked, and the SSN is never logged or saved. In your own app, run the lookup on
  your backend, never in the app.
- **New patron**: a patron VIP Preferred hasn't seen, who enrolls in the session. The sample makes a different one every time, with a new
  `patronID` and a made-up test ID number (`5555` followed by five random digits), and creates the session with
  [`patronsession/new`](https://developer.vippreferred.com/Resources/API%20Library/patron-session-new). Use it to go through enrollment and link a
  bank account from scratch. The values are in `newPatronTransactionData` in `OperatorServer.swift`. They are test values for a test environment:
  your app sends the patron's own details from your backend.

The built-in test patron's values are in `ExistingPatron.builtIn` in `OperatorServer.swift`:

| Field | Value |
|---|---|
| `patronID` | `cb7c887d-6687-4aa5-a664-31cf6c810df7` |
| `vipCardNumber` | `7210806973` |
| `dateOfBirth` | `04/15/1980` |

The session is created with [`patronsession/existing`](https://developer.vippreferred.com/Resources/API%20Library/patron-session-existing), so the patron must
already exist for your operator in the environment you chose. If this patron does not exist for your operator, replace the three values with a
patron of your own, enter a test SSN from Pavilion, or use **New patron**.

The same function sets the rest of the request: a 10.00 deposit, a new `transactionID` for every session, `productType` `0` and the `returnURL`
`closevip://done`.

## Building your own app

The sample is a starting point for the browser-session code, not for the session-creation code.

While this sample app creates its JWT token locally and accesses VIP Mobility APIs directly, this is NOT a recommended practice for production apps!
Your app should not have access to your operator secrets, and should use a more secure method of obtaining a session id such as getting it from a backend
service that holds the secret values and acts as a middle layer between the app and VIP Connect's APIs.

Before you ship:

- **Move token signing and session creation to your backend.** It holds the operator secret, calls `patronsession/existing`, and returns only the
  session id to the app.
- **Send real patron and transaction data** in place of the built-in patron, the fixed 10.00 amount and the generated `transactionID`.
- **Choose your own `returnURL` scheme**, unique to your app, and change it in every place listed under
  [Returning to the app from VIP Connect](#returning-to-the-app-from-vip-connect).
- **Keep the browser session and private mode.** Do not replace it with a WebView.
- **Use your own bundle ID, team and bank-return link**, with a different path for each build (see [Configure your app](#configure-your-app)).
- **Point at your production environment** once your operator is set up there.

What you can copy as-is: the `ASWebAuthenticationSession` block in `SessionSetupViewController.swift`.
