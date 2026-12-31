# Third-party notices

## Ice

Copyright belongs to the Ice contributors. Ice is distributed under the GNU General Public License version 3.

The menu bar membership reader and addressed menu bar reordering in MacTools are adapted from `Ice/Bridging/Bridging.swift` and `Ice/MenuBar/MenuBarItems/MenuBarItemManager.swift`. MacTools limits the operation to a selected item and uses its own timeout and readback checks.

[Source at the reviewed revision](https://github.com/jordanbaird/Ice/tree/11edd39115f3f43a83ae114b5348df6a0e1741cf)

## Scroll Reverser

Copyright belongs to the Scroll Reverser contributors. The original code is under the Apache License 2.0.

MacTools adapts the local device identification, application source classification, direction rules and event fields from Scroll Reverser. The Swift adaptation adds bounded background resolution, preserves unidentified events and binds a decision to a continuous gesture. The original license and notice are in `LICENSES`.

[Source at the reviewed revision](https://github.com/pilotmoon/Scroll-Reverser/tree/1ddb2f52e85ded8f994bca7cd95979c86586a55b)

## KeySwitch

MacTools adapts the KeySwitch modifier mapping and held-edge behavior contributed in the source repository. The adaptation retains left and right sides, limits the supported swap to Option and Command, and uses a bounded bitmask for state.

[Source at the reviewed revision](https://github.com/sky0458/KeySwitch/tree/106fa746d537d06c47a02818d2666c35645e81e2)
