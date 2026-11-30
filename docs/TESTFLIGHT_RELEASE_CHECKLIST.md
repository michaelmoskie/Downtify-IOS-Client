# TestFlight release checklist

Copy this checklist into the release tracking issue and assign it to the release milestone. Update the record if the candidate changes.

| Field | Value |
| --- | --- |
| Marketing version and build number | |
| Source commit and tag | |
| Release PR and milestone | |
| TestFlight group and availability | |
| User-facing release notes | |
| Open blockers and deferred work | |

## Verify the candidate

- [ ] Match the archive build number and source commit to the release record.
- [ ] Link relevant simulator and unit test results. Run fixture UI checks for affected flows.
- [ ] Run localization parity when strings change and verify the Release archive omits the debug harness.
- [ ] Smoke-test the candidate on an iPhone with a reachable server. Check sign-in, library sync, playback, and offline playback.
- [ ] Verify changed device flows as applicable. Record device, OS, server version, and results for Wi-Fi/cellular handoff, sign-out and server changes, or iPad layouts.
- [ ] Document checks that were skipped or failed, their impact, and whether they block distribution.

## Distribute

- [ ] Upload the verified archive and record its processing and distribution state.
- [ ] Confirm the intended group can install the exact build. Record prerelease and public beta availability separately when applicable.
- [ ] Link shipped issues and update the changelog and in-app notes for that build.
