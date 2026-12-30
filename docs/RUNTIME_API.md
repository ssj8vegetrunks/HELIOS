# HELIOS Runtime â€” Contract 1

**Status:** public alpha, Runtime 1.0.0-alpha.3 / Core 1.6.0-alpha.64.
This is an alpha release, not a certification of all Minecraft or ComputerCraft versions.

## Architecture
The standalone bootstrap embeds exactly the same provider code deployed to
`/helios/runtime/platform.lua`. The package manifest contains a separate
`runtime` package, required by Core and therefore all operating roles. The
legacy `/helios/core/compat.lua` path forwards to the runtime; existing modules
do not have to change. Providers are bundled, not downloaded individually, so
a missing JSON API does not prevent installation of the JSON provider.

At installation, the bootstrap examines its own capabilities before fetching
packages and checks operating-runtime requirements before installation of a
controller role. At every normal HELIOS startup the installed runtime inspects
the current host again. No runtime profile is inferred from a Minecraft version
or persisted as the source of truth.

## Diagnostics (read-only)
- `runtime_probe.lua` â€” full capability report, no installed HELIOS or HTTP
  required. Copy the generated file to a test computer and run
  `runtime_probe`. Optionally run `runtime_probe bootstrap` for install
  prerequisites.
- `install runtime` â€” the embedded runtime diagnostic, no network calls.
- `helios runtime` â€” the installed runtime diagnostic.
- `helios status` â€” operating profile and contract identifier.

Reports contain host/version information, providers, missing capabilities and
required/optional flags. Most checks show API presence, not hardware health or proof
that an API implements correct behavior. The bitwise provider also runs
known-answer checks during selection. No peripheral actuator
commands, network downloads, file writes or global shims occur in the probe.

| Provider | Meaning |
|---|---|
| native | Host exposes the requested API |
| bundled | HELIOS has a portable replacement for this capability |
| portable | Runtime uses a platform-independent implementation everywhere |
| missing | No supported provider was found |

Profiles: **NATIVE** means no bundled replacement was needed; **LEGACY** means
one or more was selected; **BLOCKED** means a required capability is missing.
An optional missing capability is not fatal.

## Contract surface
- `inspect([environment], [phase], [context])` returns version, contractVersion, phase,
  lua, host, craftOS, profile, ready, capabilities, missing and provisions.
  An explicitly supplied environment is for isolated detector testing.
- `requireReady(report)` returns the report or errors before operation.
- `printReport(report, [emit])` and `showReport(report)` format the report.
- `decodeJSON(source)` dispatches to native JSON or the bundled parser.
  The fallback uses its own `null` exported sentinel; arbitrary JSON consumers
  must not assume all host null semantics match.
- `hasType(name, type)` dispatches to native peripheral type matching or
  legacy getType.
- `unpack(values, [first], [last])` dispatches to table.unpack or global unpack.
- `getBitwise()` returns the five unsigned 32-bit operations used by HELIOS
  networking: band, bxor, lshift, rshift and rrotate. It selects tested native
  bit32, host-assisted legacy operations, or portable Lua. No globals are
  patched. `selectBitwise(native, legacy)` exposes selection for tests.
- `hex32(value)` formats an unsigned 32-bit value consistently on LuaJ and
  modern Lua (eight lower-case hexadecimal digits).
- `prune(values, predicate, [onRemove])` safely removes collection entries
  after traversal, avoiding legacy LuaJ next() invalidation.
- Display internally supplies missing cursor blink readback via tracked state.

## Boundaries
This is an application-level runtime, not replacement Lua bytecode/interpreter
or a CraftOS ROM patch. Its source must remain parseable by the oldest supported
interpreter; syntax absent from that interpreter cannot be polyfilled after it
has already tried to parse the file. Do not introduce unguarded modern APIs in
application code. Runtime requirements are currently conservative and shared by
the operating roles; later contracts may distinguish them by role. No
fabricated clocks or replacement network security APIs are provided. Missing
UTC epoch blocks operation. The bitwise provider must pass its known-answer
self-test; failure to supply even a portable provider also blocks operation. HTTP is necessary
only for network installation; binary package transfer remains verified during
actual download, not inferred merely from HTTP presence. Older mod-specific
peripherals still require adapters; monitor touches and hardware control need
in-game tests. Future support cannot be guaranteed without testing.

## Build and validation
Run `python scripts/build_installer.py` to regenerate packages/manifest.json,
the embedded bootstrap and runtime_probe.lua. Never hand-edit generated
provider copies. `tests/runtime_platform.lua` covers presence detection and
profile selection against mocked native, legacy, missing and offline hosts.
`tests/compatibility.lua`, `tests/display_dual_output.lua` and
`tests/legacy_detach.lua` exercise the existing portable providers and
behavioural regressions.

## Live validation: StoneBlock 1.12.2

Runtime Alpha 1 reported a single missing requirement: the full bitwise API.
The three other bundled providers were JSON, peripheral type matching and
cursor blink. Alpha 2 supplies bitwise operations without replacing the
network integrity algorithm. The provider passed 126 independent reference
vectors in the bundled LuaJ interpreter, and network tests include an
independent golden network ID; live Alpha 2 testing passed on ComputerCraft 1.80pr1 / CraftOS 1.8 / Lua 5.1.
All required capabilities passed; the bitwise provider reported host-assisted.
This certifies the capability probe on that host, not a full plant or network test.

### Alpha 3: program-scoped host APIs

The Alpha 2 standalone report passed, but HELIOS's first installed run blocked
on shell. Inspection of the CC 1.80pr1 ROM confirmed that shell is injected
into the program environment while its dofile explicitly loads into _G.
The entrypoint now provides its real shell context to inspect; shell execution
is required only for bootstrap. No global injection or bypass of genuinely
required runtime capabilities. Live integration startup passed: Core Alpha 63 reached READY on StoneBlock, detected one storage device, and rendered both the local plant overview and external Control Room monitor. No reactor or turbine was detected in the captured state. Closed-loop control, monitor touch, network interoperability, and modern-host regression remain unverified. The screenshots also show excess percentage precision; track as a separate display-formatting observation.


### Live reactor hot-attach test

Core Alpha 63 / Runtime Alpha 3 detected `BigReactors-Reactor_1` after it was
connected while HELIOS was operating. The external Control Room showed ACTIVE,
nonzero generation (219.802), fuel and waste readings, and commissioning at
6/10 output samples. Device hot-attachment, reactor telemetry, and entry into
calibration are live-confirmed. Calibration completion, dispatch under load,
and detach/reconnect stability remain to be confirmed.
User confirmed that touching the external Advanced Monitor successfully navigates the Control Room.

### GitHub installation validation and public alpha promotion

The same compatibility-branch installer was tested on StoneBlock 1.12.2
(ComputerCraft 1.80pr1 / CraftOS 1.8) and ATM10 v7.2 (Minecraft 1.21.1 /
CC:Tweaked). Test revision: `d7c0cfce62b3b74270d817750f91589727e697af`.

- StoneBlock: fresh GitHub installation passed, the installed runtime passed
  required capability checks, and Alpha 63 detected reactor and storage
  hardware. The local preview also demonstrated reactor hot-attachment,
  calibration entry, and external monitor touch navigation.
- ATM10: GitHub deployment passed; all 34 installed package files matched
  the test build, and the Control Room reported SYSTEM READY with active
  power reactor dispatch and stable turbines. The modern runtime report,
  independent fresh-state commissioning, reboot, and protected networking
  tests remain to be completed.
- No universal compatibility claim is made. Draconic lifecycle and world
  reload behavior are separate from this runtime validation.

Historically, the public-alpha bootstrap defaulted to `testing/public-alpha`; its
package contents are identical to the tested revision. For an older CraftOS
host, use two separate commands:

```lua
wget https://raw.githubusercontent.com/ssj8vegetrunks/HELIOS/testing/public-alpha/install.lua helios-install63
helios-install63
```

Use a new Advanced Computer for independent testing. After installation,
run `helios runtime`, then `helios`. The original issue #4 concerned an
incorrect download size, reproduced with the older text-mode HTTP transfer.
Binary transfer preserves the final newline, and package size verification
remains enforced. Reporter confirmation is still requested.

## Validated public alpha channel (Alpha 64)

The main bootstrap defaults to main; the development bootstrap remains on
testing/public-alpha. Both resolve their selected branch to one Git commit
before downloading packages. Re-running the main installer for the existing
role selects main, retains existing settings and data, and records the
channel in configuration. Core preserves main, testing/public-alpha, and
testing/legacy-compatibility as recognized channels; language and hardware
module downloads use the recorded branch. Run helios status to verify it.

The installer and manifest must agree on Core version. Use the installer
from the intended target channel rather than a cached bootstrap from a
different release. The Alpha 64 SCRAM feature was tested in-game on the
public testing branch; the main-channel bootstrapping path has local
regression coverage and awaits an independent fresh in-game install.
