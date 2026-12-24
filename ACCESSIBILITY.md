# Accessibility

HELIOS is a Minecraft power-management suite for ComputerCraft and CC:Tweaked. We want people with different visual, motor, sensory, language, and technical needs to be able to understand their plant's status, navigate the interface, report barriers, and contribute to the project.

Accessibility should be part of normal development, not a separate edition of HELIOS. We also aim to reduce technical barriers for players using older Minecraft environments, while recognizing that platform compatibility is not the same as disability accessibility.

## Priorities

- **Do not rely on colour alone.** Operational states should include meaningful text, values, patterns, or symbols. Warnings and critical conditions should remain identifiable without distinguishing red from green.
- **Readable, configurable displays.** Preserve high contrast, clear labels, consistent layouts, and sensible use of the available terminal or monitor space.
- **Multiple input methods.** Maintain practical keyboard navigation alongside mouse and Advanced Monitor touch controls where supported. A touch screen should not be the only way to access essential functions.
- **Clear feedback and language access.** Use understandable messages, retain English fallback text, and make translations configurable.
- **Accessible operational feedback.** Keep warnings visible when audible alarms are silenced or a speaker is unavailable.
- **Broad platform access.** Prefer capability detection and tested compatibility providers over requiring every user to run the newest ComputerCraft release.

## Features available in the public alpha

The following support is implemented in HELIOS Core 1.6.0-alpha.63 (Runtime 1.0.0-alpha.3). Availability may depend on the host, selected role, renderer, and attached hardware.

| Feature | Current support |
| --- | --- |
| Colour profiles | Standard, high contrast, deuteranopia, protanopia, and tritanopia profiles. High contrast is the default for fresh installations. |
| Redundant status cues | Explicit status text, optional ASCII markers (for example, `[X]` fault, `[!]` warning, `[+]` ready), and progress indicators using patterns as well as colour. |
| Navigation | Keyboard and mouse navigation on the computer; touch navigation on supported Advanced Monitors; an Advanced text interface. |
| Display adaptation | Compact built-in plant overview and separate large-screen Control Room renderer; the monitor can fall back to the built-in interface when the custom renderer is unsuitable. |
| Language selection | US English fallback plus optional Canadian French, German, Spanish, and Pirate language packs. |
| Alarms | Visual warning text and configurable audible feedback when a supported speaker is attached. |
| Runtime compatibility | Automatic capability detection, bundled replacements where available, and an explicit report of unsupported requirements. |

### Configuring accessibility

From the HELIOS computer's shell, the following commands are available after installation:

```lua
helios accessibility list
helios accessibility set high_contrast
helios accessibility symbols on
```

Replace `high_contrast` with `standard`, `deuteranopia`, `protanopia`, or `tritanopia` to select another profile. The configured profile and marker preferences are preserved during upgrades.

In the graphical interface, the keyboard shortcuts `V`, `G`, `E`, and `A` open Reactors, Turbines, Power, and Advanced respectively; `B` returns from Advanced.

- [Detailed accessibility guide](https://github.com/ssj8vegetrunks/HELIOS/blob/testing/public-alpha/docs/ACCESSIBILITY.md)
- [Graphical monitor and navigation guide](https://github.com/ssj8vegetrunks/HELIOS/blob/testing/public-alpha/docs/GUI.md)
- [Language packs](https://github.com/ssj8vegetrunks/HELIOS/blob/testing/public-alpha/docs/LANGUAGE_PACKS.md)
- [Runtime and compatibility guide](https://github.com/ssj8vegetrunks/HELIOS/blob/testing/public-alpha/docs/RUNTIME_API.md)

## Testing and known limitations

As of December 23, 2026:

- The automated accessibility tests verify the five profile definitions, selected palette output, redundant status markers, and the ability to disable markers. They do not establish accessibility for every user or display.
- HELIOS Alpha 63 has been installed from GitHub and run on StoneBlock (Minecraft 1.12.2, ComputerCraft 1.80pr1) and ATM10 v7.2 (Minecraft 1.21.1, CC:Tweaked). Legacy Advanced Monitor touch navigation has also been confirmed.
- The compatibility runtime was developed in response to a community-reported installation barrier ([issue #4](https://github.com/ssj8vegetrunks/HELIOS/issues/4)). This validates the tested installation paths, not universal support for all hardware, game versions, or access needs.

HELIOS remains alpha software. The Minecraft terminal and monitor interfaces impose constraints on text size, input, assistive technology, and palette behaviour. Screen-reader compatibility, complete keyboard-only navigation across every module, and usability testing with people with disabilities have not been comprehensively evaluated. Some third-party modules may have different limitations or require additional configuration. No formal WCAG conformance or accessibility certification is claimed.

We welcome reports about these limitations and aim to expand testing, especially for keyboard navigation, readable small-screen layouts, colour-independent information, localization, and assistive-technology access where the underlying platform permits it.

## Contributor expectations

When contributing interfaces, modules, or documentation:

- Preserve explicit textual or numeric descriptions of important states; do not communicate meaning exclusively through colour, sound, or animation.
- Respect the user's chosen accessibility profile and status-symbol preference.
- Keep essential navigation available via the existing keyboard interface where applicable, and ensure touch targets are understandable.
- Test layout changes on both compact computer displays and supported external monitors; check that important text is not clipped.
- Preserve language fallback and use translatable strings for user-facing controls where practical.
- Use the runtime capability contract instead of assuming that every host has a recent API. Report unsupported requirements rather than silently failing.
- Preserve independent safety controls, explicit warnings, and confirmation steps; accessibility improvements must not bypass safety or authority safeguards.
- Run relevant tests (including `tests/accessibility.lua` for profile or marker changes) and document the host/version, tested input methods, and any accessibility limitations in the pull request. Screenshots or brief reproducible examples are helpful, but not required to contribute.

## Reporting accessibility barriers

Please [open an issue](https://github.com/ssj8vegetrunks/HELIOS/issues/new/choose) if you encounter a barrier. Describe what you were trying to do and what prevented you from doing it. If available, include:

- HELIOS version and role (mainframe, remote terminal, or module).
- Minecraft/modpack and ComputerCraft or CC:Tweaked version.
- Display type, input method, selected language or accessibility profile, if relevant.
- Expected and actual behaviour.
- `helios runtime` output for compatibility problems, or a screenshot if it is convenient.

You do not need to disclose a disability, medical information, or personal details to report a barrier. Please remove private information from logs and screenshots. For an operational or safety-related problem, use an independent shutdown method before testing.

Feedback is welcome even if you cannot reproduce the issue or propose a fix. Reports will help prioritize accessibility improvements, and we will distinguish between a proposed improvement, a tested fix, and a user-confirmed resolution.

## Scope

This document describes project-wide accessibility priorities and the current public-alpha feature set. The `main` branch may contain an earlier development state; use [testing/public-alpha](https://github.com/ssj8vegetrunks/HELIOS/tree/testing/public-alpha) for the validated public alpha.

Last updated: December 23, 2026.
