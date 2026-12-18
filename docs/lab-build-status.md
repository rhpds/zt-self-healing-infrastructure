= Lab build status — two-VM layout (as of 2026-12-18 19:10Z; module 2 wiring re-applied 18:45Z, recovered and re-verified 19:05–19:09Z — see "Current live state")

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
  Image: `aap-2026-12-17-v2` (`aap-2026-12-17` superseded it; 2026-12-10 image
  still in the library).
* `ao.lab` — Automation Orchestrator 2026.8 containerized.
* `web1.lab` / `test1.lab` — RHEL 10.1 clients.

== What is DONE and verified live (2026-12-17)

=== Clients registered to the Satellite (both)

* Stale Red Hat CDN identity stripped (the images shipped pointing at
  `cdn.redhat.com` with an expired certificate).
* Both register to `satellite.lab` with the `RHEL10` activation key using
  `hammer host-registration generate-command` executed over root ssh to the
  satellite (see `setup-automation/setup-satellite.sh`, entries 22–23 in
  `AGENTS.md`; the Sat shows web1.lab id 2, test1.lab id 3, Library
  environment).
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

* `setup-satellite.sh` is now the bare reference form (commit `9e4c0e2`,
  entry 23 in `AGENTS.md`): create the RHEL10 key, one
  `hammer host-registration generate-command`, `ssh bash -c` to web1.lab
  and test1.lab — no readiness wait, no client prep, no verification.
  `main.yml` loop is `satellite`, `ao`, `aap` only.
* `setup-satellite.sh`: retired-deployment hosts pins removed.
* `setup-aap.sh`: deletes jobs/project updates at provision; sets
  `CONTROLLER_URL` in the EDA settings.yaml + restarts the EDA stack.
* `setup-ao.sh`: AO->AAP integration fix + seeds the `self-healing-lab`
  bare repo served by `lab-seed-git-daemon.service` on port 9419.
* `rulebooks/satellite-rex-events.yml` + `relay/relay.yml`: the EDA
  rulebook and the relay playbook (provisioned into the ao.lab seed).
* Modules 01–02 describe the two-VM layout; `docs/image.md` deleted;
  module 05/08 solve scripts repointed at `https://ao.lab` with the static
  module-1 AO credential; `WF_ID`/`RESET_WF` unset by default (not seeded
  yet).
* `config/instances.yaml` now points the `aap` VM at `aap-2026-12-17-v2`
  (2026-12-17; the DE-baked image rebuilt with the v2 tag).
* Module-2 wiring committed and pushed as **66a11d5** (2026-12-18, squash of
  the earlier f5fab48/b68eb05); tip of `origin/testing-ao-aap`. The commit
  includes `runtime-automation/02-the-environment/setup-aap.sh` and
  `setup-ao.sh` (new), `runtime-automation/main.yml` loop now
  `satellite ao aap`, plus this file and `AGENTS.md` (+ entry 25).

== Module 2 runtime wiring (2026-12-18, fresh provision)

The fresh re-provision of 2026-12-18 (aap.lab cold-booted 2026-12-18 17:03,
clients registered at provision, REX verified) came up with the base
platform but **none** of the module-2 wiring — the 2026-12-17 wiring had
been done by hand and did not survive re-provisioning. Module 2 is now
provisioned by two `runtime-automation` hooks (run at module load, by the
same runner path as the solve buttons; pattern from `zt-satellite-basics`):

* `runtime-automation/02-the-environment/setup-aap.sh` (runs on aap.lab)
* `runtime-automation/02-the-environment/setup-ao.sh` (runs on ao.lab)

Design rules: split per host; the Satellite webhook is created from aap.lab
via the Satellite REST API (no cross-host wait anywhere); **no waits or
polling anywhere** — single pass, fail loudly, "reload module 2" to re-run
(re-runs are no-op); no changes to `setup-automation/` or the CVE content.
`runtime-automation/main.yml` now loops `satellite ao aap` (the module-2
hook is a no-op on satellite).

=== Objects created/verified live on 2026-12-18

* Controller project `self-healing-lab` id 11 (`git://ao.lab:9419/self-healing-lab`)
* EDA project `self-healing-lab` id 1, rulebook `satellite-rex-events.yml` id 1 (project_id 1)
* EDA credential `satellite-rex-events` id 2 (Basic Event Stream; static lab credential)
* EDA event stream `satellite-rex-events` id 1 (uuid `90fea10d-…`; ingest URL
  `https://aap.lab/eda-event-streams/api/eda/v1/external_event_stream/90fea10d-74d3-46df-b997-351c2d424069/post/`)
* AYW token `Self-Healing Lab EDA` (gateway token + EDA's **own** awx-tokens
  registry; EDA's `awx_token_id` resolves there, not against the gateway
  token id — the gateway token plaintext is only shown at creation, so the
  script creates both in one pass)
* EDA activation `Satellite REX Events` **id 1, running** (DE id 1,
  `source_mappings` YAML-style string; `rulebook_hash` read from
  `/api/eda/v1/rulebooks/1/sources/`)
* Satellite webhook template `Self-Healing Infrastructure - Payload` id 253
  (`<%= payload({ job_invocation_id: @object.job_invocation_id }) %>`) and
  webhook `AAP EDA Webhook` id 1 (event `actions.remote_execution.run_host_job_succeeded`)
* AO service account `relay-bot` id `c22b1aa2-248b-4ede-aa7c-af362d2c67d1`
  (client_credentials; 180-day max lifetime)
* AAP credential type id 33 `Automation Orchestrator (AO Relay) client credentials`
  (env injector `AO_CLIENT_ID`/`AO_CLIENT_SECRET`), credential `AO - relay-bot` id 5
* AAP job template `AO - Relay Satellite Event` id 12 (project 11, playbook
  `relay/relay.yml`, inventory 2, Default EE id 4) with credential
  associated via `POST /api/controller/v2/job_templates/12/credentials/`
  — **this AAP version silently ignores `credentials` in the job-template
  create body**; association is a separate call (learned 2026-12-18)
* AO skeleton workflow `Self-Healing Infrastructure Validation` id
  `e30a8ec4-7866-40bd-b91a-8e2ef4e237fa` (re-created 2026-12-18 18:45Z;
  superseded the 17:03 provision's `a15d26da-…`) (project `default`; trigger
  `webhook_trigger` with `webhook_path: self-healing-cve` and
  `authorized_service_account_ids: [relay-bot]`; placeholder activity =
  job template 10) — **published via API**
  (`POST /api/v1/workflows/{id}/versions/{v}/publish`,
  `{"name":null,"change_description":null}`); `is_enabled: true`,
  published version 1. The old "AO's API cannot publish" note is outdated.

=== Verification (2026-12-18, this environment)

* REX `uptime` on `web1.lab` (job invocations 1, 2, 3)
* invocation 3 → Satellite webhook fired → EDA event stream `events: 1`
  → activation `Satellite REX Events` **rules_fired 3**
* relay job 39 **successful** (jobs 36/38 kept as evidence of the
  credential-association bug before the fix)
* AO execution `80b0aacc-71f9-4fb8-93a6-393d760fc6f2` of
  `Self-Healing Infrastructure Validation` **completed** via `webhook_trigger`
* placeholder activity ran job template 10 (job 40, **successful**)
* Both hooks re-run as no-op (verified ~17:35Z on the 17:03 provision):
  `setup-aap.sh` → `SUCCESS: module 2 wiring complete (… activation=1 stream=1
  webhook=1)`; `setup-ao.sh` → same ids, `workflow state (is_enabled,
  published): True True`. **This did NOT hold for the 18:45Z re-wiring —
  see "Current live state" below.**

=== Current live state (2026-12-18 ~19:00Z, after the 18:45Z re-wiring) — NOT re-verified

The module-2 wiring was re-applied at 18:45Z today (likely a module reload at
18:10–18:45; commit 66a11d5 landed 18:10Z). Observed afterwards:

* Satellite webhook `AAP EDA Webhook` (id 1) re-created 18:45:36Z; target now
  `…/external_event_stream/8a5bef94-334b-459f-9559-69ee280f2245/post/`
  (event stream uuid changed from `90fea10d-…` to `8a5bef94-…`).
* AO skeleton workflow re-created and published 18:45:29Z (id
  `e30a8ec4-7866-40bd-b91a-8e2ef4e237fa`; authorized service account
  `7539f5d5-3189-41a5-8ed5-7f6af7eab837`). Zero executions since.
* **AAP job template `AO - Relay Satellite Event` is MISSING** (only JT 10
  `ao-integration-demo` and JT 6 `Demo Job Template` exist). The activation's
  `run_job_template` action targets it by name, so the event loop is broken
  until it is re-created. The hook looks up the JT by name and re-creates it,
  so reloading module 2 should restore it; the Satellite webhook, EDA stream,
  activation, credential type 33 and credential `AO - relay-bot` (id 5) are
  all present.
* 0 jobs in AAP; rules-fired counter on the activation unknown/unverified.

Recovery applied 2026-12-18 ~19:05Z: `runtime-automation/02-the-environment/
setup-ao.sh` re-ran cleanly and re-created the relay job template
(`AO - Relay Satellite Event` id 12, credential `AO - relay-bot` id 5
associated via the `/credentials/` subresource; pre-existing SA/credential/
workflow untouched, no new pair minted). Verified end to end at 2026-12-18
19:09Z: REX `uptime` on web1.lab (job invocation 2) → Satellite webhook →
EDA activation `rules_fired 2` → relay job 36 **successful** → AO execution
`96f248b6-8d1a-4f31-9e33-f7cfc6aa151a` **completed** via `webhook_trigger`
→ placeholder job template 10 run (job 38, **successful**).

=== Fresh-provision expectations

On a cold provision, module 2's hook may complete only on the second run
if the EDA project sync has not registered the rulebook yet — the hook then
exits non-zero with "reload module 2" and the re-run is a no-op otherwise.
No machinery was added to mask this (see the working-style section:
minimal complexity).

== Module 2 ("The environment") — DONE and verified live (2026-12-17)

The full event loop now works end to end:

  REX `uptime` on web1.lab (job invocation 3, succeeded)
    -> Satellite webhook `AAP EDA Webhook` fired
    -> EDA event stream `satellite-rex-events` received it (basic auth)
    -> activation `Satellite REX Events` rule fired (eventsProcessed/rulesTriggered 3)
    -> AAP job 64 `AO - Relay Satellite Event` **successful**
    -> AO execution `ba059c5e-1caf-427c-b281-a44d5ab38b6c` of
       `Self-Healing Infrastructure Validation` **completed** (webhook_trigger)
    -> placeholder activity ran job template 10 (job 65 `ao-integration-demo`, successful)

The skeleton workflow runs the AO->AAP proof job as its placeholder activity;
the real CVE remediation flow is NOT seeded (see open items).

=== Provision-time wiring (`setup-ao.sh` / `setup-aap.sh`, idempotent)

* `setup-ao.sh`: in addition to the AO->AAP integration fix, it seeds a
  bare git repo `self-healing-lab` on ao.lab (`/root/lab-seed/self-healing-lab`)
  from inline heredocs of `rulebooks/` + `relay/`, served by a systemd unit
  `lab-seed-git-daemon.service` on port **9419**. AAP and EDA spawn isolated
  EEs that cannot reach aap.lab at all (their podman spawn gets a label that
  breaks slirp host access, and file:// paths are not visible inside them),
  so both project syncs clone from `git://ao.lab:9419/self-healing-lab`
  instead.
* `setup-aap.sh`: additionally sets `CONTROLLER_URL: https://aap.lab/api/controller/`
  in `/home/aap/aap/eda/etc/settings.yaml` (before the `...` document-end
  marker, backup made) and restarts the EDA stack. Without this, **every**
  activation whose rulebook uses controller actions (e.g. `run_job_template`)
  fails at startup with `ansible_rulebook.cli - ERROR - Terminating: Invalid controller url.`
  (the installer leaves `CONTROLLER_URL` as the placeholder `default_controller_url`).

=== What was created live (all 2026-12-17)

* AO: project `self-healing-infrastructure` was created and then **deleted**
  (204) again — the skeleton workflow ended up in the `default` project
  alongside the seeded demo.
* AO: service account `relay-bot` (project `default`, id
  `f0ddc927-278a-4787-98ec-1f2e087553db`) with a `client_credentials` pair
  (identifier `nx_sa_14b407c108de4d78`, expires 2027-06; secret is only in the
  AAP credential, never in git). Authorized on the `self-healing-cve` webhook
  trigger.
* AO: `Self-Healing Infrastructure Validation` skeleton workflow (id
  `524e5a6b-53ce-4dbc-baa3-c433af39f57d`), project `default`:
  webhook trigger path `self-healing-cve` (authorized: relay-bot;
  **published + enabled by the maintainer in the AO UI**; AO's API cannot
  publish/enable workflows), placeholder activity = AAP job template 10
  (`ao-integration-demo`, connection `local`). Note: AO's API can create
  workflows but cannot edit/delete them or publish them; a first attempt
  (id `2ac88dc0-…`, invalid `placeholder` node type) is **undeletable via
  API** — deleting it in the AO UI was required (maintainer confirmed done).
* AAP: credential type `Automation Orchestrator (AO Relay) client credentials`
  (id 33, env injector `AO_CLIENT_ID`/`AO_CLIENT_SECRET`) and credential
  `AO - relay-bot` (id 5).
* AAP: project `self-healing-lab` (id 11, `git://ao.lab:9419/self-healing-lab`)
  — syncs fine (unlike anything pointing at this VM; EEs can't reach it).
* AAP: job template `AO - Relay Satellite Event` (id 12, playbook
  `relay/relay.yml`, EE `ee-supported-rhel9` (id 4), credential `AO - relay-bot`,
  org Default). Smoke-tested: job 57+62+63 (pre-publish, 404 from AO — expected),
  job 64 succeeded.
* AAP: EDA decision environment already present (`de-supported-rhel9`, id 1,
  `pull_policy: missing`). EDA project `self-healing-lab` (id 1, same git URL),
  synced; rulebook `satellite-rex-events.yml` registered (id 1). EDA credential
  `satellite-rex-events` (Basic Event Stream auth, org Default id 1) and event
  stream `satellite-rex-events` (id 1, uuid `84dacda7-148c-45ad-a327-8b19a79f1deb`,
  ingest URL `https://aap.lab:443/eda-event-streams/api/eda/v1/external_event_stream/84dacda7-148c-45ad-a327-8b19a79f1deb/post/`).
  EDA activation `Satellite REX Events` (id 1) — rulebook `satellite-rex-events.yml`,
  DE id 1, bound to the event stream via `source_mappings`, AYW token `Self-Healing Lab EDA`
  (id 1, gateway token scope `write`, 1-year expiry); **running**.
  EDA requires an "AAP" (controller) credential or an awx token for rulebooks
  that use controller actions; the activation uses the awx token.
* Satellite: webhook `AAP EDA Webhook` (id 1, event
  `actions.remote_execution.run_host_job_succeeded`, JSON POST, basic auth,
  verify_ssl off) targeting the EDA event-stream ingest URL; custom webhook
  template `Self-Healing Infrastructure - Payload` (id 253; the default
  template crashes on this Satellite — `Safemode::NoMethodError` on
  `@object.id` — so the webhook carries a minimal payload: `webhook id`,
  `event_name`, `job_invocation_id`).
* Note: the EDA/AAP projects clone from a git daemon on ao.lab (see above),
  not from GitHub, so this VM needs no outbound access for the syncs. The
  GitHub push of this branch happens from the dev session only.

== BLOCKED / not done

* Nothing for module 2 — it is wired by the runtime-automation hooks and
  verified end to end on 2026-12-18 (see the new "Module 2 runtime wiring"
  section; the 2026-12-17 hand-wired objects it describes were superseded
  by the re-provision of 2026-12-18). Remaining: seed the CVE demo content (open item 1
  in `AGENTS.md`): the real CVE finder/gates/patch activities behind the
  `self-healing-cve` trigger of `Self-Healing Infrastructure Validation`,
  `CVE Demo Reset`, and the runtime-automation solve scripts/notifications
  for modules 05–08. The event path itself is proven; only the remediation
  logic is missing.
* Historical noise in the AAP jobs view: failed relay jobs 62/63 (AO webhook
  trigger did not exist until the skeleton workflow was published), and
  jobs 62–65 include the live-verification runs. Deleting jobs is safe but
  has not been done (kept as evidence).

== Remaining work for module 2 ("The environment")

. ~~Obtain/build an EDA decision environment~~ — **done 2026-12-17** (id 1).
. ~~Push/set up the `Satellite REX Events` rulebook~~ — **done 2026-12-17**
  (`rulebooks/satellite-rex-events.yml`; EDA project `self-healing-lab`).
. ~~AO service account + AAP credential~~ — **done 2026-12-17**
  (`relay-bot`, credential `AO - relay-bot`).
. ~~Relay job template + AAP credential~~ — **done 2026-12-17**
  (`AO - Relay Satellite Event`, id 12).
. ~~AO skeleton `Self-Healing Infrastructure Validation`~~ — **done 2026-12-17**
  (id `524e5a6b-…`, published by maintainer).
. ~~Satellite webhook~~ — **done 2026-12-17** (`AAP EDA Webhook`, id 1).
. ~~End-to-end verification~~ — **done 2026-12-17** (REX invocation 3 →
  activation rule fired → AAP job 64 successful → AO execution `ba059c5e`
  completed via webhook).

== Module 2 "Definition of done"

* Satellite: web1/test1 registered, errata (incl. 88455/90449) applicable,
  Lightspeed reporting — **done**.
* AAP: activation `Satellite REX Events` present and enabled on Automation
  Decisions → Activations; relay job template visible — **done 2026-12-17**
  (activation id 1, running; job template `AO - Relay Satellite Event` id 12).
* AO: `Self-Healing Infrastructure Validation` visible on Workflows page —
  **done 2026-12-17** (project `default`, published/enabled).
* Solve button `04-the-webhook-fires` works: webhook → EDA → relay → run —
  **verified 2026-12-17** (see the event-loop transcript above).

== Resume checklist (new AAP image)

When continuing in a rebuilt AAP image, verify/do in order:

1. AAP gateway/controller are up; `setup-aap.sh` runs cleanly (host ping
   demo patch, jobs/project updates deleted, `CONTROLLER_URL` set in the
   EDA settings.yaml + EDA stack restarted).
2. AO→AAP integration is wired and `available` **and** the git seed on
   ao.lab is up (`setup-ao.sh` does both; it needs the AAP static credential).
3. EDA DE is registered **and baked into `aap-2026-12-17-v2`** (2026-12-17);
   no re-pull or re-register needed on rebuilds from that image onward.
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
* Module 2 event-stream webhook credential — static lab credential, public
  by design like the module 01 credentials (EDA credential
  `satellite-rex-events` + the Satellite webhook `AAP EDA Webhook`);
  documented in `AGENTS.md` "Credentials policy". Written by
  `runtime-automation/02-the-environment/setup-aap.sh`. The AYW token lives
  only in EDA's awx-tokens registry; the `relay-bot` client secret lives
  only in AAP credential `AO - relay-bot` (id 5).
* registry.redhat.io credentials — Red Hat registry service account
  (2026-12-17); used only at build time; present in plaintext in the
  original `aap-2026-12-10` image → rotate the account. No credential in
  `aap-2026-12-17`; `aap` podman on the VM holds only an empty `{}`
  `auth.json` (required by the receptor bind mount). Never in git.
* GitHub token — transient per push; never persisted.
* Satellite/hammer admin password — same static lab credential.

== Registration at provision time (2026-12-18, streamlined)

Client registration runs at provision time in
`setup-automation/setup-satellite.sh`, a deliberately bare adaptation of
`rh1-lb2075d-sat-lightspeed-ansible` (commit `9e4c0e2`): create the
RHEL10 activation key, one `hammer host-registration generate-command`,
`ssh root@web1.lab` / `ssh root@test1.lab bash -c` it. There is **no**
readiness wait, **no** identity strip, **no** insights/profile upload and
**no** registration verification. The stock RHEL 10.1 clients ship an
expired CDN/RHSM identity, which breaks
`subscription-manager register` without a strip; on a fresh provision the
clients may therefore fail to register, silently. See `AGENTS.md` entry 23
for the full consequence list and what to restore first (wait, strip,
verify, insights upload). Module 1's Solve button lists hosts.

== Known provision-time race (fixed 2026-12-18)

Fresh provisions ran the client setup concurrently with the Satellite's own
startup; clients registered before the Satellite could serve the `RHEL10`
activation key and failed with `Couldn't find activation key 'RHEL10'
(HTTP error code 404: Not Found)`. Fix is modeled on
`rhpds/rh1-lb2075c-sat-lightspeed` (entry 20 in `AGENTS.md`):
`setup-satellite.sh` now runs the bare reference sequence at provision
time: create the RHEL10 key, generate the registration command once,
`ssh bash -c` to each client, nothing else. The live clients were
registered before this change and are unaffected. Recovery for a broken
fresh lab: re-provision from this branch, or on the Satellite run
`sh /tmp/setup-scripts/setup-satellite.sh` after staging it — with the
caveat that the bare script does not wait for the Satellite, does not
strip the clients' stale identity and does not verify registration, so on
a fresh boot it can silently do nothing; a fresh lab where the clients
come up unregistered needs the readiness wait and the identity strip put
back (see `AGENTS.md` entry 23).
* AO `relay-bot` client secret — only in the AAP credential `AO - relay-bot`
  (id 5, credential type 33), never in git; the EDA activation authenticates
  to the controller with the EDA awx token `Self-Healing Lab EDA` (id 1,
  gateway token scope `write`, 1-year expiry).

== Known rough edges

* `utilities/lab-build`: SELinux EACCES without `:Z` on the bind mount,
  and it extracts `nookbag.zip` with `tar` instead of `unzip`.
* EE podman spawns in this AAP install get `--security-opt label=level:s0:c100,c200`
  (`DEFAULT_CONTAINER_RUN_OPTIONS`), which breaks slirp host access for
  anything bound to this VM (e.g. `git://host.containers.internal:9418/…`);
  they also cannot see the host filesystem at all (`file:///…` fails with
  "does not appear to be a git repository"). Anything that must be reachable
  from an EE therefore lives on ao.lab (the git seed on port 9419).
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
