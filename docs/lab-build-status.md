= Lab build status — two-VM layout (as of 2026-12-17)

== Purpose

This document captures exactly where the lab build stands so it can be
resumed (in particular inside the rebuilt AAP image being built outside
this environment). It is a snapshot, not a plan; see `AGENTS.md` for the
decision record.

== Topology (as wired today)

* `satellite.lab` — Satellite 6.19, org `Acme Org` (id 1), location
  `Vancouver` (id 2), `RHEL10` activation key (id 2), content synced
  (RHEL 10 BaseOS/AppStream at el10_2 stream, Satellite Maintenance,
  satellite-client). Lightspeed vulnerability service is enabled.
* `aap.lab` — AAP 2.7 containerized, RHEL 10.1. Gateway/controller/hub/EDA.
  Image: `aap-2026-12-17` (2026-12-10 image superseded, still in the library).
* `ao.lab` — Automation Orchestrator 2026.8 containerized.
* `web1.lab` / `test1.lab` — RHEL 10.1 clients.

== What is DONE and verified live (2026-12-17)

=== Clients registered to the Satellite (both)

* Stale Red Hat CDN identity stripped (the images shipped pointing at
  `cdn.redhat.com` with an expired certificate).
* Both register to `satellite.lab` with the `RHEL10` activation key using
  `hammer host-registration generate-command` executed over root ssh to the
  satellite (see `setup-automation/setup-web1.sh` /
  `setup-automation/setup-test1.sh`, already run successfully — the Sat
  shows web1.lab id 2, test1.lab id 3, Library environment).
* `ansible` user created on both clients, passwordless sudo (REX standard
  settings: SSH User `ansible` → `sudo` → effective user root).
* Satellite REX works end to end: `Run Command - Script Default` on
  web1.lab `uptime` → **succeeded** (job invocations 1 and 2).
* Insights uploads succeed; package profiles uploaded. Applicable security
  errata as seen by the Satellite include **RHSA-2026:88455** (Critical,
  ca-certificates, CVE-2026-114406) and **RHSA-2026:90449** (Important,
  libbrotli) — these are the exact IDs the lab modules reference, so
  module 02 and module 05 need NO text changes for the CVE story.
  (RHSA-2026:0845 Important/libbrotli also shows; the CVE finder policy
  (Critical first) picks 88455.)
* Note: Satellite shows both hosts as `Global Status: Error` — that is
  **expected**: it is driven by "Security errata applicable" and is
  correct for the lab (the hosts are deliberately vulnerable).
* Installed builds: `ca-certificates-2025.2.80_v9.0.305-102.el10_1` and
  `libbrotli-1.1.0-6.el10` on both clients. errata in the Satellite repo
  are real (el10_2 fix builds) and Satellite computes applicability from
  package profiles, not from `dnf updateinfo`.

=== AO ↔ AAP integration

* AO is wired to AAP: integration `AAP - aap.lab`
  (`ansible_automation_platform`, `https://aap.lab`, basic auth with the
  static module-1 AAP admin credential) with managed credential
  `AAP - aap.lab-admin`; `validation_status: available` (validated
  2026-12-17). The `ao-aap-integration-demo` workflow works (ping.yml,
  job template 10).

=== EDA decision environment (2026-12-17)

* `de-supported-rhel9` registered in EDA as decision environment id 1
  (`registry.redhat.io/ansible-automation-platform-27/de-supported-rhel9:latest`,
  org `Default` id 1, pull policy **`missing`**).
* Image pulled into `aap`'s rootless podman storage on `aap.lab`
  (714 MB) using a Red Hat registry service account.
* EDA note: decision-environment creation requires `organization_id` in the
  POST body; `organization` is rejected.

=== `aap-2026-12-17` image (2026-12-17, exported to the library)

* Built as a snapshot of the AAP VM with the DE baked in; cold-boot
  validation VM passed all checks (AAP healthy, receptor Up — it bind-mounts
  `/home/aap/.config/containers/auth.json`, so an empty `{}` must exist
  there; EDA DE id 1 present with `pull_policy: missing`; zero credential
  material; RHSM unregistered; UI 200; from a different IP).
* Scrubbed before imaging: `/home/aap/aap-install/` (subscription
  `manifest.zip` + `inventory-growth` with the registry service account in
  plaintext), registry `auth.json` except the empty `{}` stub, journals and
  rotated logs, wtmp/btmp/lastlog, machine ID; `subscription-manager
  unregister && clean` (Insights was already off; AAP analytics gathering
  disabled).
* **`aap.lab` is intended to have no internet access, ever.** The image
  needs none. (`aap-2026-12-10` likely shipped the registry credential and
  manifest baked in — the account should be rotated.)
* Images in `gs://rhdp_images/` are never overwritten; every export goes to
  a new object name.
* Exported 2026-12-17T21:27Z to `gs://rhdp_images/aap-2026-12-17.qcow2`
  (19.4 GiB) via the native Daisy workflow
  (`gcloud compute images export`, ~11 min). Daisy worked despite legacy
  notes about it hanging in this project; native exporter is the required
  path going forward (never the manual helper-VM fallback).

=== AAP housekeeping

* All stale jobs (7) and project updates (23) deleted from AAP (live
  cleanup executed via `setup-aap.sh`; counts now 0).
* AAP host `host.containers.internal` (id 3, inventory 2) has
  `ansible_connection: local` (seeded integration-proof host).
* Job template 10 / inventory 2 (seeded demo content) untouched.

=== Repo state (`rhpds/zt-self-healing-infrastructure`, branch `testing-ao-aap`)

* `setup-web1.sh` / `setup-test1.sh` rewritten to self-register the
  clients to the satellite (ansible user, identity strip, hammer
  `generate-command` over ssh, insights upload); `main.yml` loop now
  includes `web1` and `test1`.
* `setup-satellite.sh`: retired-deployment hosts pins removed.
* `setup-aap.sh`: deletes jobs/project updates at provision.
* Modules 01–02 describe the two-VM layout; `docs/image.md` deleted;
  module 05/08 solve scripts repointed at `https://ao.lab` with the static
  module-1 AO credential; `WF_ID`/`RESET_WF` unset by default (not seeded
  yet).
* `config/instances.yaml` now points the `aap` VM at `aap-2026-12-17`
  (2026-12-17).

== BLOCKED / not done

* Satellite webhook → EDA: **not created** (webhook list is empty).
  Event to use: `actions.remote_execution.run_host_job_succeeded` (REX job
  succeeded; module 02/03/04 semantics).
* AO skeleton workflow `Self-Healing Infrastructure Validation`
  (`self-healing-cve` webhook trigger): **not created**.
* AO service account for the relay (`relay-bot` or similar), with minimum
  permission to invoke the `self-healing-cve` webhook: **not created**.
* Relay job template `AO - Relay Satellite Event` + AAP credential:
  **not created**.
* EDA project/rulebook/activation `Satellite REX Events`
  (module 04's "CVE Pre-Prod Validation" activation): **not created**.

== Remaining work for module 2 ("The environment")

. ~~Obtain/build an EDA decision environment~~ — **done 2026-12-17**:
  `de-supported-rhel9` pulled into `aap`'s podman storage and registered
  in EDA (id 1). NOTE: this is live state only — the `aap-2026-12-10`
  image predates it, so any AAP image rebuild must re-pull and re-register.
. Push (or set up) an EDA rulebook `Satellite REX Events` that matches
  Satellite REX-succeeded events and calls the AAP job template
  `AO - Relay Satellite Event`; create the EDA project pointing at this
  repo, sync it, create the activation (`CVE Pre-Prod Validation`,
  rulebook `Satellite REX Events`) on the `webhook` event stream.
. Create the AO service account + token; store as an AAP credential.
. Add the relay playbook to the repo (e.g. `relay/relay.yml`) and the
  job template `AO - Relay Satellite Event` in AAP (playbook=relay.yml,
  credential=the AO token credential; extra_vars carries the Satellite
  event payload).
. Create the AO skeleton workflow `Self-Healing Infrastructure Validation`
  (webhook trigger path `self-healing-cve` + one placeholder activity).
. Create the Satellite webhook → the EDA event-stream URL.
. Verify the loop: REX `uptime` on web1 → rules-fired +1 → AO *Runs* shows
  a run with the trigger payload.

== Module 2 "Definition of done"

* Satellite: web1/test1 registered, errata (incl. 88455/90449) applicable,
  Lightspeed reporting — **done**.
* AAP: activation `Satellite REX Events` present and enabled on Automation
  Decisions → Activations; relay job template visible — **DE done
  2026-12-17 (`de-supported-rhel9`, id 1); activation pending**.
* AO: `Self-Healing Infrastructure Validation` visible on Workflows page —
  **not started**.
* Solve button `04-the-webhook-fires` works: webhook → EDA → relay → run.

== Resume checklist (new AAP image)

When continuing in a rebuilt AAP image, verify/do in order:

1. AAP gateway/controller are up; `setup-aap.sh` runs cleanly (host ping
   demo patch, jobs/project updates deleted).
2. AO→AAP integration is wired and `available`
   (`setup-ao.sh` does this; it needs the AAP static credential).
3. EDA DE registered **and baked into `aap-2026-12-17`** (2026-12-17); no
   re-pull or re-register needed on rebuilds from that image onward.
   (Older images: re-pull + re-register manually.)
4. EDA project/rulebook/activation, AO service account, relay job
   template, Satellite webhook, AO skeleton workflow — in any order, but
   webhook target needs the EDA event-stream URL (step 4 before 6).
5. Run the REX smoke test and confirm the AO run appears.
6. Update this status document and `AGENTS.md` (open items; new decision
   log entry) in the same change.

== Credentials locations (never in git except lab image credentials by design)

* Module 01 lab credentials (Satellite / AAP / AO admin) — in
  `content/modules/ROOT/pages/01-introduction.adoc` and `AGENTS.md`;
  used by the setup scripts.
* registry.redhat.io credentials — Red Hat registry service account
  (2026-12-17); used only at build time; present in plaintext in the
  original `aap-2026-12-10` image → rotate the account. No credential in
  `aap-2026-12-17`; `aap` podman on the VM holds only an empty `{}`
  `auth.json` (required by the receptor bind mount). Never in git.
* GitHub token — transient per push; never persisted.
* Satellite/hammer admin password — same static lab credential.

== Known rough edges

* `utilities/lab-build`: SELinux EACCES without `:Z` on the bind mount,
  and it extracts `nookbag.zip` with `tar` instead of `unzip`.
* `aap.lab` SSH host keys change on every boot (the imaging scrub truncated
  the machine ID; cloud-init regenerates it per boot). If ssh fails with
  host-key mismatch, remove the stale `compute.<id>` line from
  `google_compute_known_hosts` in `~/.ssh/` and retry.
* Registration scripts rely on root ssh satellite ↔ clients (present in
  these images; it is also how REX was verified).
* `Global Status: Error` on the two clients is intentional (vulnerable
  hosts with applicable errata).
* AO recurring background executions (Integration Health Check /
  Integration Resource Discovery, every 5 min) keep accumulating; AO
  executions cannot be deleted via API.
