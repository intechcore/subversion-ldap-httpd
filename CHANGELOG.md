# Changelog

All notable changes to this image are recorded here. The format is loosely based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Image tags are
`<Subversion version>-<n>`; `<n>` counts the builds for one Subversion version.

## [Unreleased]

### Added
- A real LDAP authentication test: Apache binds against an OpenLDAP server from
  `ghcr.io/intechcore/openldap` and lets an LDAP user in, a wrong password gets 401. Until now the
  tests only checked that the LDAP modules were enabled.
- A test that python-ldap imports.
- Tests of the rebuild check `runtime-package-updates.sh` on the built image: which packages it
  watches, that it reports only upgrades of those, and that a failed `apt-get update` fails it.
  A stub stands in for apt-get.
- `tests/contract.sh`: every feature and configuration path in the README must have a test. Runs
  in the lint job.
- Build provenance and SBOM attestations for every release, checked with `gh attestation verify`. OpenSSF Scorecard workflow and README badges. arm64 builds and tests run on native runners instead of QEMU.
- `SECURITY.md`, `CONTRIBUTING.md` and `.editorconfig`.
- The rebuild releases when apt has a newer version of a package of the running server:
  `apache2ctl`, httpd, the enabled modules and the libraries they link. Before, an Apache update
  without a CRITICAL or HIGH CVE waited for the next base image.
- The release notes list the Apache HTTPD version next to Subversion.
- OCI labels: title, source, documentation, licenses, vendor, authors, revision and created.

### Changed
- The rebuild check runs every night instead of every Monday.
- The weekly rebuild releases for vulnerabilities in Debian packages only, which a rebuild
  upgrades. A binary copied or downloaded in changes only with a new pinned version, which
  Renovate brings as an input change. Before, its findings released an unchanged image on every
  run. They stay in the Trivy issue.
- The healthcheck runs [container-healthcheck](https://github.com/intechcore/container-healthcheck)
  instead of curl, and curl is no longer in the image. It asks `http://127.0.0.1:8080/` as before.
  `HEALTHCHECK_PORT` and `HEALTHCHECK_PATH` set where it asks.
- Releases are automatic. The Rebuild workflow also runs on each push to `main` that changes the
  `Dockerfile`, and releases a change of it since the commit of the published image. A merged
  Renovate update of the base image now reaches the registry without a manual step.
- Renovate takes its common rules from the shared preset `github>intechcore/renovate-config`, which also turns on OSV vulnerability alerts.
- Release notes summarize the release for people instead of listing the commits. They start with
  the rebuild reason or the Subversion update, then the CHANGELOG entries added since the previous
  release, then a table of Subversion and the base image. The commits follow in a collapsed block.
  `.github/scripts/release-notes.sh` writes them.
- The weekly rebuild names each Trivy finding it fixes in the release notes: CVE, package,
  installed and fixed version.
- CI cancels the older run of a pull request on a new push, and every job has a time limit.
- The Trivy summary and tracking issue come from a local action, the same in each intechcore
  image repository.
- ShellCheck runs a pinned version that Renovate updates.
- `SECURITY.md`, `CONTRIBUTING.md` and `.editorconfig` follow the shared templates. The changelog
  keeps one Unreleased section; older per-release sections moved below.

### Removed
- `vim` and `mc` are no longer in the image. Nothing in the image uses them, and they brought
  ten packages with them. Edit mounted files on the host instead of in the container.

### Fixed
- A release checks the head of `main` again after the build and publishes nothing when it moved. It creates the GitHub release before it moves `latest`, so a refused tag leaves `latest` where it was.
- A release only publishes the head of `main`. A queued rebuild of an older commit no longer moves
  `latest` back. A manual release from another branch no longer moves it either.
- Only the CI run for the head of `main` updates the Trivy tracking issue. A duplicate issue is closed.
- `runtime-package-updates.sh` fails when `ldd` cannot read a binary. Before, the gap read as "no
  updates".
- `tests/contract.sh` matches a contract comment as a whole line, not as a prefix. An empty
  Features or Configuration section in the README fails the check.
- A release moves `latest` and the version tag only after it signed the image. Before, a failed
  signing left them on an image without provenance and without a GitHub release, as in
  `1.14.5-23`.
- `docker stop` stops Apache gracefully. Before, the shell of `apache2ctl` stayed PID 1 and
  ignored the stop signal, so docker killed the container after the grace time. `apache2ctl` now
  execs Apache, also when a compose file overrides the entrypoint with a shell that runs
  `exec apache2ctl`. The stop signal is `SIGWINCH`, so running requests finish first.
- The weekly rebuild stops when it cannot resolve the digest of the base image. Without
  `pipefail`, a failed lookup gave an empty digest, which the rebuild took for a rebuilt base
  and released an unchanged image.
- The release notes compare a release with the last release before it, not with the highest
  version tag. A withdrawn or lower release would otherwise stay the base of every later note,
  as it did in intechcore/openldap.
- The Rebuild workflow never started since releases are signed: it called the release without
  the `id-token` and `attestations` permissions the release needs. It grants them now.
- A release counts the git tags as taken build numbers, next to the package tags, and never
  attaches to an existing tag. A deleted package or release can no longer free a number.
- A release fails when the package API cannot list the published tags, instead of counting from
  an empty list.

## History before automatic releases

The images up to 1.14.5-2 were released by hand. Later releases take their notes from the
Unreleased section above.

### 1.14.5-2 - 2026-09-23

#### Added
- Weekly `Rebuild` workflow. It releases the next build when the `debian:trixie-slim` base image
  was rebuilt under the same tag, or when Trivy finds fixable CRITICAL or HIGH vulnerabilities in
  the published image.
- Renovate tracks the exact image tag in the README.
- One `ci.yml`: ShellCheck, Hadolint, actionlint, zizmor, `trivy config`, the integration tests
  on amd64 and arm64, and a Trivy scan. CRITICAL fails the build, HIGH goes to a tracking issue.

#### Changed
- Base image `debian:stable-slim` → `debian:trixie-slim`, so an automatic rebuild never moves to
  the next Debian release.
- GitHub Actions are pinned by commit SHA.
- The Release workflow builds and tests each architecture on its own job and pushes exactly the
  tested image. Before, arm64 was published without a test.

### 1.14.5-1

First release on ghcr.io: Apache Subversion with LDAP authentication on Debian 13.
