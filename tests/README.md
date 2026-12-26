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
