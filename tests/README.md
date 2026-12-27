# InfMap regression checks

Run the offline checks from the root of the addon with Lua 5.4.

```sh
lua tests/review_checks.lua
```

The runner checks chunk transitions, moving and stationary collision clones, coordinate conversions, traces, player movement, terrain, sound delivery, OBJ imports and noise. It exits with code 1 for a failed invariant and 2 for a test error. The first 38 checks reproduce the review of upstream commit `8dac2c7`.

The runner translates GLua operators, comments and `continue` statements for this checkout and uses small stand-ins for engine APIs. Update its file list and syntax adapter when adding modules or changing GLua syntax. Run the game checks below after modifying physics, rendering, replication or sound.

## Comparing two revisions

To check the loader and procedural math against the version before the refactor, pass the root of a separate checkout at `a1a00ed`.

```sh
lua tests/compare_versions.lua ../infmap-before
```

The comparison records both realms' file discovery, distribution and include order. It also checks binary floating-point results for noise and Gaussian samples with caching on and off, plus the arguments and call order of the fractal callbacks. Use a trusted checkout because this test executes its Lua code.

## Generation benchmark

Run the benchmark in a fresh Lua 5.4 process from each checkout. Use the same runner for every revision. For example, from this branch with the earlier checkout at `../infmap-before`, run the following commands in a POSIX shell.

```sh
runner="$PWD/tests/review_checks.lua"
lua "$runner" --benchmark
(cd ../infmap-before && lua "$runner" --benchmark)
```

This mode runs the cloud hook and 25 terrain tiles with simulated engine calls. It checks the workload, including 1,267,209 cloud rectangles and 540,000 mesh vertices. It reports elapsed times for each phase and their sum. Compare medians across repeated runs and alternate the order of the checkouts. Use the median of the individual sums for the combined time.

The phases run sequentially here. In the game they overlap, and actual rendering, physics and networking also affect frame times.

## Wiremod

With a local [Wiremod](https://github.com/wiremod/wire) checkout, run the additional test with its root directory as the argument.

```sh
lua tests/wiremod.lua ../wire
```

This loads the checkout's E2 extension preprocessor, compiles the generated Lua and tests registration, the client help entry, coordinate conversion and strict and non-strict handling of an unavailable height function.

## Two-client game checks

Use a disposable multiplayer `gm_infmap` session with only this addon. Set `sv_lan 1` before starting the map. Use separate client ports for local instances. A second local instance may need `+net_usesocketsforloopback 1`.

1. Rest a crate on another crate and change only the supporting crate's chunk. The upper crate should fall. Restore both positions and verify contact on the server and matching movement on each client.
2. Move a welded pair, a pulley and a vehicle across both X seams. Detach a moving body outside a seam. Confirm it wraps on its own. Repeat the vehicle run with 1, 132 and 500 props and check the clone immediately after its update.
3. From both sides of each seam, aim line, hull and entity traces at an uncloned target. Compare the original entity, hit position and fraction on all three instances. Test filters against a cloned target too.
4. Position a prop before spawning it. Move it out and back within one tick, then clean up the map. Check for one collider per occupied surface. Join late and check chunk offsets and collider batch IDs.
5. Check swimming at world heights −6,000 and −20,000 and dry movement at 14,000. Float a vertical 200 × 10 × 10 plank centered 50 units above the water.
6. Start a loop, disconnect and reconnect a listener, move the emitter out of range, stop it and return it. Each connected client should receive one stop and no new start. Repeat with a start and stop entirely out of range.
7. Test both values of `infmap_legacy_planets`, reloading the map between runs. In legacy mode sector (−14, 4) produces a radius 1,125 Earth at chunk (−724, 208, 288). Check the rendered surface against the collision mesh.

## Driven vehicles and camera transitions

Use a private Sandbox session on `gm_infmap` with no other addons. For comparisons, keep the same tick rate, frame cap and view settings.

1. Spawn the stock Jeep and Jalopy on flat terrain outside the metal spawn platform. Let each settle and then hold forward. Each should rest on its tires, accelerate and steer. Test the airboat separately as a control.
2. Drive each car across X = ±10,000 and Y = ±10,000 in both directions. Check that the driver stays seated, the suspension follows the chassis and the car continues in the original direction without an upward launch. Test a passenger seat on a welded vehicle as well.
3. For a quantitative check, capture the chassis and wheel physics objects immediately before and after the server wraps the vehicle. Compare each wheel's position relative to its chassis, linear velocity and spin. Check the third return value of `GetWheelContactPoint` after the next physics step. The native teleport clears contact during the wrap itself.
4. Cross on foot and in noclip, then repeat in first-person vehicle view. Look for a jump forward followed by a frozen or backward frame. Compare world-space camera positions by adding the viewer's chunk offset times the chunk width to the raw render origin. The raw coordinate alone changes by a full chunk at a crossing.
5. Repeat with third-person view and a custom render override. Both should keep their existing behavior. Switch views and leave the vehicle at the seam. Check that no temporary overrides or teleport points remain.

The Lua tests use simulated engine calls. Native wheel contacts, interpolation and cockpit rendering require an in-game check.

## Airboat spawning and cross-chunk interaction

Use the stock Sandbox spawn menu in a private `gm_infmap` session. Disable other addons and choose flat grass away from the metal spawn pad.

1. Spawn the Airboat on the ground, wait about 0.8 seconds, enter and leave the throttle idle. It should settle near the hit point and accelerate normally when you press forward. Repeat with different headings and in a neighboring chunk. Check that a raised spawn, a frozen prop platform, a duplicated boat and an underwater spawn get no extra lift.
2. Put a crate, two unfrozen human ragdolls and a Jeep a few hundred units beyond X = 10,000. Watch the ragdolls fall and come to rest. Walk across and back while keeping the group in view. Repeat looking the other way. Check that both bodies stay visible, in the same poses relative to the crate. Check a frozen pose straddling the seam too.
3. With the crate across the boundary, aim at it and press the physgun beam. Sweep sideways and release. Repeat with the beam already on before aiming, a frozen crate, a crate centered seven units beyond the seam and a welded pair. Check the original entity moves, the weld keeps its spacing and right-click freeze persists. Carry a prop across in both directions while a second player watches.
4. Deny the target in a server `PhysgunPickup` hook. Verify no pickup occurs and the frozen prop stays at the original world position and chunk. Repeat with a world-anchored group. Remove the test hook before testing ordinary pickups again.
5. Send an unfrozen ragdoll through the seam in both directions. Repeat while the viewer crosses. Look for an abrupt rotation, disappearance or a pose drawn on the opposite side of the map. Compare the per-bone angles, velocity and spin immediately before and after the server wrap.
