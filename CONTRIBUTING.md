# Contributing to IPM

## Process - Contributions, Review, and Prioritization

IPM's primary maintainers are a highly invested cross-departmental team within InterSystems. We welcome community contributions, but at times may have limited bandwidth for thorough reviews alongside our own IPM- and non-IPM-related work.

In general:
* Regressions - InterSystems will review and merge PRs urgently (target: <1 week)
* Other bug fixes - InterSystems will review and merge without a milestone associated with the issue (target: within 1 month)
* Features are more complicated. We need to ensure alignment with the overall IPM roadmap and existing design.
    * To avoid wasting contributors' time, InterSystems signoff on the spec is required before PR review and strongly advised before implementation work begins.
    * If a feature issue is assigned to an InterSystems employee, that means that work may be in progress. Contributors should verify with the assignee before beginning work.
    * For community-requested features, it is appropriate to report a GitHub issue and then create a Discussion to hone the spec. The final spec will go into the issue. While pending spec, the issue will be given the "needs spec" label and should not be actioned.
    * Features we would like to see or implement in a certain timeframe will have an associated milestone.
    * Features where we would particularly welcome community contribution will have the "help wanted" label.

Pull request reviews will cover code style and quality, architectural consistency, and correctness to spec.

---

## Style Guide
As a general principle, try to copy the style of the existing code. If you are working in VS Code, use the formatting in `.vscode/settings.json`.

### Syntax and Structure
* Use full, unabbreviated command names: `set`, `quit`, `write`, instead of `s`, `q`, `w`.
* Write one command per line—avoid combining operations with semicolons or unnecessary chaining.
* Use blank lines generously to separate logical sections within methods.
* Place opening braces on the same line as control structures (`if`, `for`, `while`, `try`, `catch`).
* Avoid postconditionals except in simple, idiomatic cases
    * Acceptable: early loop exits (`quit:key=""`) or conditional output (`write:verbose !,"message"`)
### Variable Naming
* For variable naming, use descripive names that convey purpose
* Avoid `p-` and `t-` prefixes
### Error Handling
* Use try-catch blocks for error handling
* Throw errors with `$$$ThrowOnError()` for methods that return a status or `$$$ThrowStatus($$$ERROR($$$GeneralError,$$$FormatText("<Descriptive message> %1",<details from a variable>)))` to construct a custom error status
* Check status with `$$$ISERR()` or `$$$ISOK()`
* All return statuses should be handled either by throwing errors or special handling if not fatal
### Comments
* Use `//` for inline comments
* Use `///` for method and class-level documentation

---

## Technical Guide

### Developing IPM in Docker Containers (*RECOMMENDED*)

To implement new features, enhance existing capabilities, or fix known bugs, we strongly recommend setting up a local dev environment with Docker containers.

#### Commands
To develop IPM inside Docker containers, run the following command directly:
```bash
git clone https://github.com/intersystems/ipm
cd /path/to/cloned/ipm
git checkout <target-branch> # consult with other IPM developers on which branch your PR should be targeted
git checkout -b <new-branch-name>
docker compose up -d --build
```
This will spin up 3 (or 4, if you're working on v0.10.x) containers, which are:
- `ipm-iris-1`, a container that has the repo-version IPM built in the USER namespace, where the management portal (52773) is published to the host OS at 52774. On the Docker network, this container has the hostname `iris`.
- `ipm-registry-1`, a container with a zpm-registry pre-configured, where the username is `admin`, the password is `SYS`, and the management portal (52773) is published to the host OS at 52775. On the Docker network, this container has the hostname `registry`.
- `ipm-sandbox-1`, a container with a vanilla IRIS instance, where the management portal (52773) is published to the host OS at 52776. On the Docker network, this container has the hostname `sandbox`.
- `ipm-oras-1`, a container WITHOUT any IRIS instance. This container is based on [zot](https://github.com/project-zot/zot) and provides an OCI image registry, with port 5000 published to the host OS at 5001. On the Docker network, this container has the hostname `oras`.

The **registry** container runs [zpm-registry](https://github.com/intersystems-community/zpm-registry), the InterSystems community-maintained package registry — this is the same software that powers [pm.community.intersystems.com](https://pm.community.intersystems.com). The **oras** container runs [zot](https://github.com/project-zot/zot), a lightweight open-source OCI registry. OCI registries are the industry-standard type used by tools like Artifactory; zot is included here for easy local testing.

#### Important Notes
- In both `ipm-iris-1` and `ipm-sandbox-1`, the IPM repo itself is mounted at `/home/irisowner/zpm/`.
- Sometimes `ipm-registry-1` doesn't install zpm-registry properly; you may need to perform the following steps to manually make it work:
  - Run `docker exec -it ipm-registry-1 /bin/bash` to access the container.
  - Inside the container, run `iris session iris` to access the IRIS instance.
  - Inside the IRIS instance, run `zn "REGISTRY"` and `zpm "install zpm-registry"` to install and configure the registry. When this finishes successfully, the registry will be up and running, accessible to other containers at `http://registry:52773/registry`.
- If any of the ports 52774, 52775, 52776, or 5001 are in use, you may need to modify the port forwarding configuration in `docker-compose.yml`.
- **Windows only:** If you see an error like `ports are not available: exposing port TCP 0.0.0.0:52775 ... An attempt was made to access a socket in a way forbidden by its access permissions`, this may be a WinNat conflict. In a terminal running as administrator, run:
  ```
  net stop winnat
  docker-compose up -d
  net start winnat
  ```
- Docker Compose 2.17 or newer with BuildKit is required. The `oras` service automatically selects the Zot Linux image for Docker's target CPU architecture (`arm64` or `amd64`), including on macOS and Windows using Linux containers. Use `docker compose up -d --build` to pull the latest architecture-specific image; `docker compose pull` does not fetch build base images.

#### Development
The VS Code workspace settings in `.vscode/settings.json` automatically connect to the IRIS instance on 52774. With the "Compile on Save" VS Code option enabled, saving any IPM source file will automatically compile it into the running `ipm-iris-1` container.

To get a shell inside the container:
```bash
docker exec -it ipm-iris-1 bash
```
From there, run `iris session iris` to open the IRIS shell, then `zpm` to enter the IPM shell.

To point the IPM instance at the **registry** container (zpm-registry):
```
repo -r -name local -url http://registry:52773/registry -username admin -password SYS
```

To point the IPM instance at the **oras** container (OCI registry):
```
repo -o -name zot -url http://oras:5000/
```

You can browse the contents of the zot registry at [http://localhost:5001/home](http://localhost:5001/home) in your browser.

The `auth-test` and `auth-private` namespaces of the zot registry require credentials. See [tests/oras/README.md](tests/oras/README.md) for the test users and their access.

If you need to shut down all the containers (either to switch to another branch or to revert back to a clean state) involved in the `docker-compose.yml`, run the following command in the project folder:
```bash
docker compose down --remove-orphans --volumes
```
From time to time, you may also want to remove unused Docker data to save disk space, as insufficient disk space may cause `docker compose up` to fail.
```bash
docker system prune -a
```

#### Convenience Scripts: `ipm` and `iriscli` (IPM 0.10.7+)

The repo ships two bash scripts that wrap common IRIS interactions so you don't have to type `iris session iris` boilerplate every time. When IPM is installed on Unix/Linux, they are automatically copied to `~/.local/bin/` and `~/bin/` (if it exists), making them available on PATH in most environments including the dev containers.

**`ipm`** — runs a single IPM/ZPM command non-interactively and exits:
```bash
# List installed packages
docker exec -it <container-name, e.g. ipm-iris-1> ipm list

# Install a package
docker exec -it <container-name, e.g. ipm-iris-1> ipm install zpm-registry

# Run tests for a module
docker exec -it <container-name, e.g. ipm-iris-1> ipm test mymodule -only

# Using docker compose exec (works for any container defined in docker-compose.yml)
# Note: must be run from the directory containing docker-compose.yml
docker compose exec iris ipm list
```

**`iriscli`** — opens an interactive IRIS terminal session:
```bash
# Either this command
docker exec -it <container-name, e.g. ipm-iris-1> iriscli

# Or this equivalent command (must be run from the directory containing docker-compose.yml)
docker compose exec -it iris iriscli
```

`iriscli` also accepts an ObjectScript script file, executing each line and then halting:
```bash
docker compose exec -it iris iriscli /path/to/demo.script
```

A sample `demo.script`:
```objectscript
zn "USER"
write $zversion,!
zpm "list"
```

> **Namespace:** Both scripts respect the `IRIS_NAMESPACE` environment variable, or accept `-U <namespace>` as the first argument. For example: `docker exec -it <container-name> ipm -U %SYS list`.


### Developing IPM in an Existing IRIS Instance
If you already have an IRIS instance running and you want to test IPM in this instance, run the following command:
```bash
git clone https://github.com/intersystems/ipm
cd /path/to/cloned/ipm
git checkout <target-branch> # consult with other IPM developers on which branch your PR should be targeted
git checkout -b <new-branch-name>

iris session <YOUR-INSTANCE-NAME>
```
Create a new namespace. Then, inside the instance terminal, switch to that namespace and run:
```objectscript
do $System.OBJ.Load("</path/to/ipm/repo>/preload/cls/IPM/Installer.cls", "ck")
do ##class(IPM.Installer).setup("</path/to/ipm/repo>/", 3)
```

#### Caveats
- This approach is NOT recommended in a library namespace that ships with any ISC product (%SYS, HSLIB, etc.). You can develop on those instances but in a fresh namespace.
- If your current instance doesn't run on 52774 with an empty prefix, you need to manually edit VS Code settings (either via GUI or `.vscode/settings.json`) in order to automate VS Code compilation on your instance.
- When you switch to another Git branch, previous changes may carry over. For example, if you created and compiled a new class `%IPM.MyClass.cls` on branch A and switched to branch B, that class may still be visible in your instance. Consider manually deleting the IPM package using `$System.OBJ.DeletePackage("%IPM")` before switching branches if needed.

---

### Testing
There are 2 kinds of tests in IPM: unit tests and integration tests. You can find all the test cases in the `tests/` folder.

-  To run all the unit tests, use `zpm "zpm test -only -v"`;
-  To run all the integration tests, use `zpm "zpm verify -only -v"`;

where the `-v` is an optional verbosity flag.

Some tests involve publishing to test registries, such as the ones in `ipm-registry-1` and `ipm-oras-1`. If those tests fail, check if those 2 containers are running on the correct ports and endpoints. Tests can also fail for other reasons. Typically, you can run both tests on an unchanged codebase to establish a baseline first. After development, if it doesn't incur new failures beyond the baseline, then your changes should be fine. We also have CI to double-check all unit/integration tests when you open a pull request.

#### Creating Tests

It may often be necessary to create small, specific modules to test functionality. To do so, there are two main approaches.
##### 1. File System Based (module.xml + Source Directory)
Test modules are stored as complete directory structures in `tests/integration_tests/Test/PM/Integration/_data/` with:
- A `module.xml` file
- Source code files in subdirectories (typically `src/`)
- Dependencies in a `.modules` directory
- Any other required resources

###### Implementation Example
```
_data/simple-module/
├── module.xml
└── src/
    └── Test.pkg
```

The `module.xml`:
```xml
<?xml version="1.0" encoding="UTF-8"?>
<Export generator="Cache" version="25">
  <Document name="simplemodule.ZPM">
    <Module>
      <Name>simplemodule</Name>
      <Version>0.0.1+snapshot</Version>
      <SourcesRoot>src</SourcesRoot>
      <Resource Name="Test.pkg"/>
    </Module>
  </Document>
</Export>
```


Note: Individual modules may be placed in subdirectories, so multiple modules can exist in a given directory in `_data`, e.g.

```
_data/simplest-module/
├── 1.0.0
├──── module.xml
├── 2.0.0
├──── module.xml
```

###### How to Use in Tests
Using inherited `GetModuleDir()` helper
```objectscript
Method TestSimpleModule()
{
    set moduleDir = ..GetModuleDir("simple-module")
    set sc = ##class(%IPM.Main).Shell("load " _ moduleDir)
    do $$$AssertStatusOK(sc,"Loaded module successfully")
}
```

##### 2. XData Blocks (In-Class XML Definition)
Test modules are defined as XML blocks within the test class using ObjectScript's `XData` blocks. These contain the module manifest XML that matches the module.xml format.

###### Implementation Example
```objectscript
Class Test.PM.Integration.Scopes Extends Test.PM.Integration.Base
{
    XData ServerModule1 [ XMLNamespace = "http://www.intersystems.com/PackageManager" ]
    {
    <?xml version="1.0"?>
    <Module>
      <Name>HS.UNITTEST1</Name>
      <Version>0.0.1</Version>
    </Module>
    }
}
```

###### How to Use in Tests
Call the inherited helper method `ReadXDataToModule()` from the Base test class:
```objectscript
Method TestEverything()
{
    do ..ReadXDataToModule(tOrigNS,"ServerModule1",.tModule)
    // Do some testing...
}
```

### Installer Testing
It may be handy to test creation of an IPM installer as part of your workflow. Here's how to do that locally:

```
docker-compose exec iris bash

iris session iris
zpm "repo -r -name registry -url ""http://registry:52773/registry/"" -username admin -password SYS"
zpm "publish zpm -verbose"
halt

cd /home/irisowner/zpm && wget http://registry:52773/registry/packages/zpm/latest/installer -O zpm.xml
```

Now you have zpm.xml at the top level of your git repo and can test installation from e.g. a full IRIS instance on your host environment. (Don't worry, it's in .gitignore!)

---
### Pull Request (PR)
Before creating a Github PR, make sure you document the changes involved in `CHANGELOG.md` and add unit/integration tests in the `tests/` folder.

## Releasing

1. Merge a release-prep PR that adds `## [X.Y.Z] - <date>` to `CHANGELOG.md`. `module.xml` already says `X.Y.Z-SNAPSHOT`, so the PR doesn't touch it.
2. Wait for push CI on the merge commit to pass on every image. If one image fails on a flake, rerun that job.
3. In the Actions tab, run the `Release` workflow. Pick the branch under "Use workflow from" and enter `X.Y.Z`.

```
maintainer: merge release-prep PR (CHANGELOG "## [X.Y.Z] - date")
maintainer: run "Release" workflow (Use workflow from: <branch>, version=X.Y.Z)
   |
   v
prepare   SHA = head of <branch> at dispatch
          check: X.Y.Z is plain semver, tag vX.Y.Z absent,
                 X.Y.Z == version base at SHA, CHANGELOG has [X.Y.Z]
          gate:  every image in the current matrix has a successful
                 "build (<image>)" check run on SHA
   |
   v
release   one job, on the main image only:
          build the zpm image from SHA with X.Y.Z stamped,
          publish it to a temporary registry, download the installer XML
          load the installer into a clean container, assert zpm reports X.Y.Z
          create DRAFT release vX.Y.Z at SHA, notes from CHANGELOG,
          upload zpm-X.Y.Z.xml and zpm.xml
          publish zpm to pm.community from the same image  (skipped if present)
          draft -> published, latest only if highest stable version
```

The release stays a draft until the last step, so a failure leaves at most a draft. Rerunning the failed job is safe.

### Bumping the version
`module.xml` holds `X.Y.Z-SNAPSHOT`, the next unreleased version. CI fails unless `X.Y.Z` is newer than the highest stable tag (`vX.Y.Z` with no suffix) in the branch's history. The first PR after a release must bump `module.xml` to the next `-SNAPSHOT`, and CI names the version to use. A minor or major bump is setting `X.Y.0-SNAPSHOT` or `X.0.0-SNAPSHOT`, at any time.

| Last stable tag reachable | `module.xml` | Result | Why |
|---|---|---|---|
| v0.10.10 | 0.10.11-SNAPSHOT | base 0.10.11 | release pending |
| v0.10.11 | 0.10.11-SNAPSHOT | fail: "bump it to 0.10.12-SNAPSHOT" | first PR after the release |
| v0.10.11 | 0.11.0-SNAPSHOT | base 0.11.0 | minor bump, any time |
| none | 0.10.0-SNAPSHOT | base 0.10.0 | new line, no tags yet |
| v0.10.9 | 0.10.10-SNAPSHOT | base 0.10.10 | numeric, not string, compare |

### Maintenance releases
Run `Release` from the maintenance branch, for example `v0.10.x`. That branch needs `.github/workflows/release.yml` and `.github/scripts/version-base.sh`, and it must be in the `on:` branch lists in `main.yml` and `changelog.yml`. A maintenance release isn't marked latest on GitHub when a newer version exists.

### Releases published by hand
A release published from the GitHub UI gets no installer assets and no pm.community package, and the `Release Guard` workflow fails on it. To recover, delete that release and its tag, then run `Release`.
