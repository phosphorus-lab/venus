# Venus

Venus manages Vita projects on x86-64 GNU/Linux. Venus is built from three planets. Each planet has a `venus.toml` and a `src/` directory.

| Planet | Source | Responsibility |
| --- | --- | --- |
| `venus` | `src/` | CLI commands, argument parsing and project scaffolding |
| `project` | `planets/project/src/` | Read manifests, resolve targets, register dependencies and publish import maps |
| `toolchain` | `planets/toolchain/src/` | Check and build targets with the Vita compiler |

The root executable imports `project` and `toolchain`. The toolchain also imports its sibling through its own manifest:

```toml
[dependencies]
project = "../project"
```

The path points to the directory containing the other planet’s manifest. Its `[lib]` table specifies the source entry. Use `venus check` in a library planet to check it on its own.

Nightly builds follow master, changed beta candidates ship weekly, and stable pairs are reviewed every four weeks. [Release calendar and approval process](https://github.com/phosphorus-lab/vita/blob/master/docs/release-train.md)

## Install

Install or update Venus on x86-64 GNU/Linux with glibc. Release binaries are built on Ubuntu 24.04.

```sh
curl -fsSL https://raw.githubusercontent.com/phosphorus-lab/venus/master/install.sh | sh
venus --version
```

The installer verifies the release checksum and places the executable in `~/.local/bin`. Add that directory to `PATH`. Set `VENUS_INSTALL_ROOT` to an absolute prefix to change the destination. To pin a release, use `VENUS_RELEASE=v0.0.2 sh` on the right side of the pipe.

Install the [Vita compiler](https://github.com/phosphorus-lab/vita#readme) and Clang to check, build, and run projects. Venus looks for the compiler in `VITAC`, then on `PATH`, then in a sibling Vita checkout under `target/release` or `target/debug`.

## Build Venus from source

Use a Vita compiler with support for compiler-reported progress to build this checkout. The [release workflow](.github/workflows/release.yml) pins a compatible Vita revision. From the project root, build a new executable with the installed Venus:

```sh
venus build --release
./build/release/venus --version
```

With only `vitac` and Clang installed, build the first executable directly. The integration tests use this checkout-local `./venus`.

```sh
vitac -O2 src/main.vita -o ./venus
./venus build --release
```

## A first project

```sh
venus new hello
cd hello
venus check
venus run
venus build --release
```

Project and target names can contain single internal hyphens. For example, `venus new name-my-friend` produces an executable named `name-my-friend`. A library dependency named `my-tools` is imported as `#my_tools;`. Workspace references and dependency paths keep their original spelling. Choose distinct import aliases when two dependency names normalize to the same identifier.

The new project contains a `venus.toml`, a runnable `src/main.vita`, and a `.gitignore` for generated artifacts. Commands locate the nearest project starting at the current directory.

```toml
[project]
name = "hello"
version = "0.0.1"

[target.hello]
source_dir = "src"
entry = "main.vita"

[target.inspect]
source_dir = "tools"
entry = "inspect.vita"
```

The default target has the project name. Write `venus run inspect` to select another. Debug builds use `-O0` and go in `build/debug/`. Release builds use `-O2` and go in `build/release/`. An executable is replaced after a successful build. `venus run hello -- arg1 arg2` passes arguments directly to the executable and returns its exit status.

## Local library dependencies

```sh
venus new --lib geometry
cd hello
venus add ../geometry
```

Run the first command alongside the `hello` directory. Venus reads the library project’s name and records its path relative to the consuming project.

```toml
[dependencies]
geometry = "../geometry"
```

The library specifies its public entry in its own manifest.

```toml
[project]
name = "geometry"
version = "0.0.1"

[lib]
source_dir = "src"
```

The starter library in `src/lib.vita` exports `identity`. In the executable project:

```vita
#geometry;
#stdlib::io;

fn main() { io::writeln(geometry::identity(42)); }
```

Inside a library, `venus check` checks its declarations and `venus build` writes `build/debug/<planet>.o`. With `--release`, the object goes in `build/release/`. A library declares functions without a `main`. Its `[lib]` entry defaults to `lib.vita` inside its source directory. Venus reads dependency sources for types and generic specialization. Each package sees its own direct dependencies. A dependency entry can use a different alias in the manifest, and a collision with a same-named local module is reported at the import.

`add`, `fetch`, `check`, `build` and `run` resolve the dependency graph. Venus passes resolved dependency aliases and library entries directly to vitac. Standalone compiler and editor sessions can resolve imports from project manifests once registry dependencies have been fetched. Version control should contain manifests and source files.

## Registry library planets

A registry stores immutable published versions of library planets. By default Venus uses `$HOME/.venus/registry`. Set `VENUS_REGISTRY` to a writable directory to publish there or to an HTTP(S) base URL to download from a registry served as static files.

```sh
export VENUS_REGISTRY="$HOME/my-registry"
venus new --lib geometry
cd geometry
venus publish
cd ../hello
venus add geometry@0.0.1
venus run
```

If the library declares `namespace = "math"` in `[project]`, consumers use `venus add math/geometry@0.0.1`. The imported alias is the library name, and the qualified Vita import is also available.

`venus publish` uses the library's manifest name, optional namespace, and exact `major.minor.patch` version. A second publication of the same identity and version is rejected. A published planet contains its UTF-8 project files, excluding hidden files and directories, build output, and local caches. Symlinks, nested projects, workspace dependencies, and ordinary path dependencies are rejected. Use `venus add` with a version to pin each registry dependency before publishing a library that depends on other planets.

Venus records the precise version and SHA-256 in an ordinary relative dependency path in `venus.toml`:

```toml
[dependencies]
geometry = ".venus/registry/_/geometry/0.0.1/0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
```

The suffix here is illustrative. `venus add` computes the actual hash, verifies the manifest identity, and installs the library. Commit `venus.toml` and ignore `.venus/`, which contains downloaded sources. `venus fetch` reconstructs all pinned dependencies, including transitive dependencies and workspace members, after a fresh checkout. `venus check`, `venus build`, and `venus run` perform the same resolution when needed. Installed packages are checked against their pinned digest and contents on each resolution, so a working checkout can continue offline. If a cached package has changed, remove its directory and run `venus fetch`.

A static HTTP(S) registry serves `<namespace>/<name>/<version>/planet.bundle`, with `_` used for planets without a namespace. Serve the registry directory produced by `venus publish` at the configured base URL. HTTP registries are download-only; use a local writable directory to prepare publications. The first `venus add` trusts the configured registry to supply the requested version. Use HTTPS for a remote registry and commit the resulting digest for subsequent reproducible builds. SHA-256 checking requires `sha256sum`, and HTTP(S) downloads require `curl`. Exact stable versions are supported; version ranges, pre-release versions, and authenticated remote publishing are outside this release.

Run `sh tests/registry.sh` with a checkout-local Venus executable to exercise local publishing, transitive resolution, offline builds, integrity checks, and HTTP downloads.

## Workspaces and output directories

A root manifest can group projects under explicit member aliases. Each member keeps its own manifest and dependencies.

```toml
[build]
target_dir = "target/venus"

[workspace.members]
math = "planets/math"
string = "planets/string"
```

A member can take a dependency from the root member table.

```toml
[dependencies]
string = { workspace = true }
```

Venus searches parent directories for the nearest workspace that lists the consuming project. It looks up `string` in that workspace’s `[workspace.members]` and resolves its path relative to the workspace manifest. Running Venus from the member directory uses the same dependency. A quoted dependency path remains relative to the consuming project.

From a workspace-only root, `venus check` or `venus build` processes every member. `venus build math` selects a single member, and `venus run app` runs an executable member. Workspace outputs use their member aliases. For example, a debug build of the math library produces `target/venus/debug/math.o`. Running from a listed member or its source directory builds only that member, using the workspace target directory, profile cache and member alias. Additional named targets use `<target_dir>/<profile>/<alias>--<target>` and share the profile cache. A manifest can also declare a project alongside its workspace members. Running Venus at that root builds or checks its own project, and running it inside a listed member shares the root output directory. An unlisted project uses its own settings.

`[build] target_dir` also works in an ordinary project. Relative paths start at the manifest directory. Executables, library objects and incremental caches go under that directory. The default is `build`. The workspace root stores the last full workspace object index in `<target_dir>/<profile>/objects.list`. Vita's Cargo build consumes this index to package native stdlib objects with the compiler.

During an interactive `venus build`, the active planet appears beside a horizontal track and the completion count. A single-target build counts compiler units, including cached units and a native companion when present, plus one step for linking an executable. The workspace display counts finished targets when building several together. The moon cycles through phases while each target builds. The solid portion shows completed work and the dotted portion shows the remainder. Completed lines include the planet name, its declared version when available, and its directory (relative to the workspace for members). The final `Ready` line reports total elapsed build time. Up-to-date targets show `Steady`, and executable links show `Linked`. Compiler diagnostics stay in the terminal history. Redirected output retains one artifact path per line. `NO_COLOR` disables colors and `TERM=dumb` disables the animation.

## Format source files

Install `vitafmt` and add it to `PATH`, or set `VITAFMT` to the formatter executable. Run `venus fmt` in a project to format its library and target source trees. `venus fmt inspect` selects a named target. From a workspace-only root, `venus fmt` formats all listed members, and `venus fmt math` selects the member with alias `math`.

```sh
venus fmt
venus fmt --check
venus fmt inspect --check
```

Default mode writes the formatted Vita sources. The `--check` flag reports a nonzero exit status when formatting changes are needed, leaving the files intact. Venus skips hidden directories, generated build output, cached dependencies, and nested projects within a source tree. The formatter does not require a build or a registry fetch.

## Incremental builds

Venus compiles the root and its dependencies into separate native objects. Targets built from the same project share a cache in `build/debug/incremental/` or `build/release/incremental/`. A repeat build resolves imports and validates cached inputs and outputs. When they match, Venus reuses the executable. After an edit, Vita rechecks the program and recompiles the objects whose generated code or native compile inputs changed, then relinks if needed. An API or generic specialization change can affect several planets.

The cache is local to the build tree. Source files and manifests remain the inputs for future builds. Run `venus clean` to remove both Venus build profiles and their incremental caches. From a listed member it cleans the shared workspace outputs. Other files at the top of `target_dir` are preserved. Run `./tests/incremental.sh` with a checkout-local executable to verify object reuse and linking with a three-planet project.

## Manifest scope

Venus reads a TOML subset covering the tables above, bare identifier keys, double-quoted paths, blank lines and comments. Names use ASCII letters, digits and underscores, starting with a letter or underscore. Entry files belong to the project that declares them. Dependencies can refer to local directories, workspace members, and SHA-256-pinned registry planets. Paths containing spaces and Unicode work.

New projects start at version `0.0.1`. Existing manifests can omit `version`. Each target and library resolves `entry` relative to its own `source_dir`, which is relative to the manifest directory and defaults to `.`.

A target can also specify `native = "host.c"` (relative to the manifest directory) to compile one C companion source and link it with the Vita target object. Run `./tests/smoke.sh` with a checkout-local executable to exercise new projects, transitive dependencies, debug and release executables, and preservation of the previous output on a failed build.

A library may set `namespace = "image"` in `[project]`. A direct dependency on that library can import it by its qualified project name, for example `#image::bytes;`, or by the alias in `[dependencies]`. Both imports resolve to the same library entry.
