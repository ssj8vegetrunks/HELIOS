# Public Alpha testing guide

## Modular installation checks

For each role, start from a fresh CC:Tweaked computer and run the bootstrap. Confirm that
`helios status` reports the selected role and that unrelated role directories are absent:

- Mainframe: `/helios/mainframe` and `/helios/modules` exist; `/helios/terminal` and
  `/helios/draconic` do not.
- Remote Terminal: `/helios/terminal` exists; Mainframe hardware modules and Draconic role files do
  not.
- Draconic Guardian: `/helios/draconic/controller.lua` exists; Mainframe and Terminal files do not.
- Draconic Profiler: only the profiler files exist under `/helios/draconic`.

Repeat a Mainframe upgrade from Alpha 26 with little free space. Configuration, calibration,
facility data, custom names, installed languages, and `/helios/data` must survive. Deselecting
Event Viewer, the Control Room GUI, or the discovery probe must leave those optional program files
absent while normal control and the dependable built-in interface continue operating.

## Before testing

1. Back up the ComputerCraft computer directory or test on a fresh computer.
2. Record the CC:Tweaked computer ID and attached peripheral names.
3. Keep an independent manual shutdown available for powered equipment.
4. Test the Probe before proposing support for unknown hardware.

## Suggested test order

1. Run `discovery_probe.lua` and save its complete output.
2. Install HELIOS as a Mainframe or Remote.
3. Confirm restart/resume behavior before connecting live demand.
4. Confirm telemetry remains current while navigating every screen.
5. Test ordinary controls, then disconnect/reconnect modems and peripherals.
6. Test safety behavior only under controlled conditions.

The standalone Draconic Guardian has a validated live baseline. Public Alpha
testing should look for reproducibility and integration issues; avoid changing
its control constants or wiring assumptions during an unrelated test.

## Defect report

Include:

- HELIOS/Core version and Git branch or commit;
- Mainframe, Remote, Probe, Guardian, or module-template context;
- Minecraft/modpack and CC:Tweaked versions;
- computer ID and `peripheral.getNames()` results;
- exact steps, expected result, actual result, and exact error;
- whether restart reproduces it;
- screenshots plus Probe output when hardware discovery is involved.

Never publish world files, server addresses, passwords, tokens, or private
network information with a report.

## Master SCRAM (Alpha 64)

Developer in-game test: passed; the operator reported that Master SCRAM
functioned properly. This is confirmation of the feature test, not a claim
that every individual case in the matrix below has been verified.

Master SCRAM is available on the mainframe graphical view (including the core
toolbar drawn over custom monitor GUIs). F8 arms the control and F9 starts a
five-second abort window. The two touch targets are deliberately separated.
F8 or the ABORT touch target cancels before the deadline; arming without
confirmation expires after 15 seconds. Maintenance is independent. The existing
individual Guardian emergency command is never subject to this countdown.

After expiry, HELIOS persists the latch and discovered target identities in
`/helios/data/master-scram` before dispatching shutdown. The mainframe bypasses
automatic and manual governor dispatch while latched. Existing adapter
read-back verifies ordinary reactors and turbines (zero turbine flow limit and
inactive). Storage and telemetry remain online; Guardians retain responsibility
for containment and safe cooling. No Guardian is marked stopped until fresh
post-command telemetry confirms OFF, a cold/offline reactor and a persisted
shutdown intent. Upgrade Guardian and Mainframe together for this feature.
A missing device or failed storage checkpoint must not be reported as complete.

The reset is a second guarded operation: F8 arms reset after every known target
has been verified; F9 explicitly resumes automatic operation. Touch RESET and
RESUME are separate locations. A missing or permanently retired facility will
remain unconfirmed; there is intentionally no force-reset bypass in this
preview. Restore communication or use a disposable test world for that case.
The mainframe advanced/manual controls and normal UI exit are unavailable
while the SCRAM sequence is active. Rebooting during the abort window cancels
the uncommitted request; rebooting after latching retains the shutdown.

### Test matrix (StoneBlock and ATM10)

- Arm; wait 15 seconds: the control locks again, without stopping anything.
- Arm and initiate; abort before five seconds: normal dispatch continues.
- Arm and initiate; allow expiry: verify reactor/turbine stop and storage remains.
- Test the second touch location with keyboard F8/F9 and monitor touch.
- Disconnect a controlled device just before/after expiry; confirm it is
  unverified, reattach it and verify that it is stopped without restarting.
- Reboot a latched mainframe: verify no governor activation during boot.
- Test a commissioned Guardian; confirm safe cooling, fresh OFF telemetry,
  and no restoration of an older remote generation request on reboot.
- Test a speaker, no speaker and disabled audible alerts; countdown tones,
  persistent visual indication, and alarm acknowledgment must behave correctly.
- Test every installed language and both native/monitor views.
- Verify a remote viewing terminal shows SCRAM status but never control buttons.
- Test a monitor-only mainframe or duplicate-ID conflict: no actuator authority.
- Once all targets are verified, arm RESET and deliberately RESUME automatic.

The Event Viewer, when installed and enabled, records transitions and
unconfirmed target names. Run `tests/master_scram.lua` before any release.
