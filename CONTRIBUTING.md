# Contributing to Downtify for iOS

## Report a bug

Search [existing issues](https://github.com/michaelmoskie/Downtify-IOS-Client/issues) first. Include the app version and build from About, device model, OS version, Downtify server version if relevant, steps to reproduce, and what you expected to happen. For playback and connection bugs, include whether you were on Wi-Fi or cellular and whether the problem happens offline or during a network change. Remove credentials, private server addresses, and personal data from screenshots and logs.

## Pick up an issue

Comment on the issue with the part you want to take on. [German localization review](https://github.com/michaelmoskie/Downtify-IOS-Client/issues/115) is an example of a contribution that can start with a device check and wording feedback.

## Submit a pull request

Link the issue and describe the user-facing change. Follow the [build instructions](README.md#build-and-test-on-a-mac) and run the relevant [simulator checks](docs/SIMULATOR_AUTOMATION.md). Report which checks passed, which device or simulator and OS you used, and any scenarios that still need verification. Include screenshots for visual changes where useful. If behavior depends on real audio, a real server, or a network transition, describe any device testing separately from fixture results.

For releases, use the [TestFlight checklist](docs/TESTFLIGHT_RELEASE_CHECKLIST.md).
