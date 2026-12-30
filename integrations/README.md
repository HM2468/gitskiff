# Integrations

Code that runs inside third-party systems to connect them to Gitskiff. Nothing
here is part of the Rails application or the Go services: the other system
loads it, and it talks to Gitskiff over the public webhook and callback
contract.

| Directory | Runs in | Purpose |
|---|---|---|
| [jenkins/](jenkins/README.md) | Jenkins controller | Shared Library `gitskiff` (`shared-library/`): reads a CI trigger and reports the pipeline and check results back; the README also covers the local Jenkins stack |

## How it fits together

A project keeps its own pipeline definition (`Jenkinsfile`) in its own
repository; that file says **what** to run. The library here holds **how** to
report to Gitskiff, so no project has to copy the callback code. Jenkins is
configured with it once, and every pipeline loads it with `@Library('gitskiff')`.

The library is optional for a pipeline that calls the callback API itself. In
this repository the root `Jenkinsfile` and the local Jenkins stack
(`docker/jenkins/casc.yaml`) use it.

## Changing something here

- The library follows the callback contract of
  [docs/design/cicd_design.md](../docs/design/cicd_design.md): change both
  together.
- It is trusted code that handles the callback token, so changes need a code
  owner's approval (`CODEOWNERS`).
- A new integration gets its own subdirectory, named after the system it runs
  in, with a README and a row in the table above.
