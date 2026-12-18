# AGENTS.md — context for agents working in this repository

Read this file before making changes. It captures the state of the lab, the
decisions that led here, and the exceptions that will surprise you if you
discover them yourself. It is a decision record, not a verbatim transcript.
Last updated: 2026-12-18. Branch: `testing-ao-aap`.

## What this repository is

Antora-based lab content for the "Self-Healing Infrastructure" ZeroTouch /
showroom lab. The lab demos a closed loop: Satellite REX job on `web1.lab`
→ Satellite webhook → Event-Driven Ansible → Automation Orchestrator (AO)
workflow → two human approval gates (AI advises, deterministic guard checks,
human decides) → production gets patched and re-verified.

Read order for a new agent:

1. `README.adoc` — current layout and image provenance.
2. `docs/lab-build-status.md` — current state of the in-flight lab build
   (what is wired, what is blocked, resume checklist). Read this second.
3. `content/modules/ROOT/pages/01-introduction.adoc` — credentials and lab
   flow; modules 02–08 walk the attendee through the CVE remediation.
4. `config/instances.yaml` + `ui-config.yml` — VM definitions, routes, tabs.
5. `setup-automation/` — provision-time scripts run as root on each VM
   (via `main.yml` + the ZeroTouch ansible-runner bastion API).
6. `runtime-automation/` — per-module solve scripts run via the showroom
   "solve" button API. NOTE: the CVE workflows are not seeded yet; see
   open items.

## Working style: minimal complexity

This repository's provision-time scripts follow the reference labs
(`rh1-lb2075c`/`rh1-lb2075d…-sat-lightspeed`) on purpose. **Err on the side
of minimal complexity.** In order of preference:

1. **Match the reference labs' shape.** A few lines that do the essential
   thing in one pass. `setup-automation/setup-satellite.sh` is 17 lines
   and the lab provisions successfully — do not grow it without a
   measured reason.
2. **Add machinery only for observed failures, never for anticipated
   ones.** No readiness waits, retry loops, verification gates or
   uploads unless a real failure has been observed in the lab. Guard
   against the race you have *seen*, not the ones you can imagine.
3. **Prefer one obvious path over layered fallbacks.** If the happy path
   works, keep it. Fallbacks, retries and "just in case" steps multiply
   untested code paths and make failures harder to see.
4. **Empirical beats theoretical.** A bare script proven by a real
   provision (see decision log 23/24) outweighs a cautious script that
   was never run. Verify by provisioning, then simplify to what worked.
5. **Docs state what the script does, not what would be nice.** Do not
   claim safety rails that are not in the code (see entry 23).

When tempted to add a wait, a retry, a verification or an extra upload,
stop and ask: has this ever failed here? If not, leave it out and keep
the script readable. Nothing here should surprise a reader who has read
the reference labs.

## Current architecture

- `satellite.lab` — Satellite, preseeded with demo CVEs (`ca-certificates`
  Critical, `libbrotli` Important), `web1.lab` and `test1.lab` registered.
- `aap.lab` — AAP 2.7 containerized on RHEL 10.1 VM (`aap-2026-12-17-v2`;
  2026-12-17 image with the EDA decision environment baked in; older images superseded),
  gateway on 443 (envoy), UI at `/ui/`. Controller API reachable at
  `/api/controller/v2/ping/` (and `/api/gateway/v1/ping/` for gateway).
- `ao.lab` — Automation Orchestrator 2026.8 containerized on RHEL 10.1 VM
  (`ao-2026-12-10`), UI/API on 443, Podman stack managed by user `ansible`
  (uid 1009) via quadlets in `/home/ansible/.config/containers/systemd/`;
  systemd user units `ao-pod.service`, `ao-{backend,worker,background-worker}.service`.
- `web1.lab` — production host; `test1.lab` — pre-provisioned clone.
- AAP and AO are **clean platform installs**. The CVE workflows are NOT
  seeded (see exceptions).

## Credentials policy (deliberate — do not "fix")

- Lab image credentials are **public by design** and live in
  `01-introduction.adoc` (Satellite `bc31c9a6-9ff0-11ec-9587-00155d1b0702`,
  AAP `NR0vllLwgbH0wFC3qH7ymuKj`, AO `OdnHKvNKsMwANglRdgRunoQY`).
  Keep them; do not invent new users or rotate passwords.
- The module 2 event-stream webhook credential is **public by design** too
  (like the module 01 credentials): EDA/Satellite basic auth for the
  `satellite-rex-events` event stream, username `satellite-rex-events`,
  password `16f53b540d8cc6b0e7cf2825d70974259236630d` (written by
  `runtime-automation/02-the-environment/setup-aap.sh`). The AYW token lives
  only in EDA's own awx-tokens registry (`/api/eda/v1/users/me/awx-tokens/`);
  the `relay-bot` client secret lives only in AAP credential
  `AO - relay-bot` (id 5). Neither is in git.
- They authenticate against the lab VMs only. Never reuse them anywhere
  else; they were issued for the lab images and the demo environment.
- The AO→AAP integration deliberately uses AAP basic auth (username `admin`
  + the password above), not a personal access token. AO's "Ansible
  Automation Platform" credential type accepts either.
- A GitHub token was used to push `testing-ao-aap` (transient
  credential helper, nothing persisted to git config). **The token is
  redacted from all committed content. The user should rotate it — it was
  pasted in plaintext.**
- AO session JWTs printed by curl commands during debugging were discarded;
  any appearance in future logs should be treated as compromised.
- **The Red Hat registry service account used for the 2026-12-10 AAP build
  was present in plaintext on the build VM** (`/home/aap/aap-install/…/inventory-growth`,
  `registry_password`) and in the installer `manifest.zip`; both were baked
  into `aap-2026-12-10`. The 2026-12-17 image scrubs them (see decision log
  entry 16), but the account is effectively exposed through the original
  image: **the user should rotate it.** Runtime needs no registry access.

## Decision log (why things are the way they are)

1. **Prior single-node deployment retired.** The lab previously used a
   point-in-time clone of the live automation-orchestrator demo cluster
   (in GCP project `tmm-instruqt-11-26-2021`). It carried the full demo
   state, but it was heavy and the data couldn't be split out of the
   image. Replacement: two small RHEL 10.1 VMs running containerized
   AAP/AO on Podman, with satellite + web1/test1 added later.
2. **Clean images carry only the ping integration demo.** `aap-2026-12-10`
   and `ao-2026-12-10` do not contain the CVE workflows, the EDA activation,
   or the "Self-Healing Infrastructure Validation" / "CVE Demo Reset"
   workflows. `config/instances.yaml` and `ui-config.yml` are wired; the lab
   content and `runtime-automation/` have been updated for the two-VM
   layout, but the CVE workflows are still not seeded.
   **Status as of 2026-12-17:** see `docs/lab-build-status.md` — clients
   register to the satellite, errata 88455/90449 applicable, REX works;
   EDA is completely unwired (blocked on a Decision Environment image).
3. **Static credentials everywhere.** User directive: credentials are the
   static ones documented in module 01. The AO AAP integration credential
   uses basic auth; no per-provision token minting.
4. **Fix in place, keep IDs.** The pre-seeded `ao-aap-integration-demo`
   workflow references integration `12e09fe8-abf3-4b59-8625-721d8be01c84` and
   credential `49b031dc-74ba-4940-88e1-3cf09cee94e0`. The fix updated both
   records in place (renamed to `AAP - aap.lab` / `AAP - aap.lab-admin`)
   rather than creating replacements, so the seeded demo needed no changes.
5. **AO's SSRF guard blocks private `base_url`.** `https://aap.lab` resolves
   to RFC1918 `10.129.23.89`; AO rejected it: "base_url must not resolve to
   a private, reserved, or cloud metadata address." The supported escape
   hatch is `APP_INTEGRATION_URL_ALLOWED_HOSTS=["aap.lab"]` (exact-hostname,
   lowercased; cloud metadata endpoints are always blocked). Set on
   `ao-backend`, `ao-worker`, `ao-background-worker` (read at write time and
   at runtime resolution). Requires container recreate — quadlet Podman
   units build `--env` from the unit files, so `podman restart` is NOT
   enough; `systemctl --user restart ao-*.service` is.
   - Quadlet pitfall: the value must be wrapped so the container receives
     literal JSON: `APP_INTEGRATION_URL_ALLOWED_HOSTS="[\"aap.lab\"]"` in the
     `.container` file. An unescaped value reaches the app as `[aap.lab]`
     and the API crash-loops (incident 2026-12-17 ~14:10 UTC; reverted and
     corrected). Backups of the untouched files are next to the quadlets:
     `/home/ansible/.config/containers/systemd/ao-{backend,worker,background-worker}.container.bak-20261217`.
6. **Boot order is not controllable.** AAP and AO race at provision time and
   either can lose. Everything waits (up to ~30 min) for both sides;
   `setup-ao.sh` polls `https://ao.lab` (ingress answers) and
   `https://aap.lab/api/gateway/v1/ping/` until `"status":"good"`;
   `setup-aap.sh` waits for the AAP gateway alone. Never assume one is up
   because the other is.
7. **Scripts must be idempotent and boot-tolerant.** Both setup scripts
   re-run cleanly (verified): AO fix leaves the allowlist alone if it's
   active and just re-asserts credential/integration/validation; AAP fix
   leaves the host variable alone if already `ansible_connection: local`.
   The ansible-runner invocation uses `ignore_errors: true`, so failures
   surface only as non-zero exits in `/tmp/setup-scripts/setup-<host>.log`.
8. **Seeded demo host pointed nowhere.** `host.containers.internal` only
   resolved in the old OpenShift environment; on the RHEL VM the seeded
   `ping.yml` fails with SSH "Network is unreachable" (jobs 22, 31; jobs
   24/28/30 succeeded when the image was built elsewhere). `setup-aap.sh`
   patches that host (id 3, inventory 2 / job template 10) to
   `ansible_connection: local`; job 32 passed. This is an integration-proof
   smoke test — it never needed SSH.
9. **New-provision fixes belong to `setup-automation`, not to the live
   VMs.** Fresh provisions come from the baked images, so both fixes were
   encoded in the setup path on branch `testing-ao-aap` (commits `af1d107`,
   `51b5fb2`). The live VMs currently carry the same state, hand-applied —
   that is not what matters; the scripts are what provisions must rely on.
10. **Branch `testing-ao-aap` for the test provision.** Created from `main`
    on 2026-12-17 to run a fresh provisioning against this branch before
    merging. Commits must build on it or target it until it is reviewed.
    Repo-local git identity matches existing history (Matthew Yee
    <yee.matthew@gmail.com>).
11. **Old jobs and project updates are deleted at provision time.** The
    baked images carry stale seeded job history (on 2026-12-17 the live
    AAP had 7 jobs — 3 failed, 4 successful — and 23 project updates —
    5 failed, 18 successful — all in terminal states). The demo only needs
    job template 10 / inventory 2 / the AO→AAP integration; history is
    noise for attendees. `setup-aap.sh` therefore removes, after the
    gateway wait and host patch: all entries from
    `/api/controller/v2/jobs/` and `/api/controller/v2/project_updates/`
    (repeatedly fetch and DELETE until no deletable records remain).
    Non-terminal records (pending/running/waiting) are skipped, not
    deleted; per-item delete failures are logged and counted;
    unreachable/auth failure of the API exits non-zero so it surfaces in
    the runner log. Workflow jobs / ad-hoc commands / inventory updates
    are intentionally out of scope. AO workflow executions are NOT
    deletable at all: the AO API exposes no delete for executions
    (`GET`/`POST` only; the UI has no delete either) — 90 executions
    existed on 2026-12-17, mostly the recurring scheduled "Integration
    Health Check" / "Integration Resource Discovery" runs (every 5 min,
    and they keep reappearing regardless). Direct Postgres removal from
    the `executions` table (cascades to `activity_execution`) was
    considered and explicitly declined; `setup-ao.sh` is left unchanged.
12. **All changes land on `testing-ao-aap`.** Any fix for the test
    provision is committed to this branch until it is reviewed and merged;
    do not push fixes to `main` or to other branches. No git credentials
    are persisted in this environment — pushes require a transient token
    supplied per session (see open items).
13. **All references to the retired single-node deployment were removed.**
    On 2026-12-17 the repo was scrubbed: `docs/image.md` (the retired
    build/verification log, including its retired credentials) was
    deleted; `setup-satellite.sh` no longer pins retired routes in
    `/etc/hosts`; `runtime-automation/04–08` were repointed at
    `https://ao.lab` with the static module-1 AO credential, and the dead
    workflow IDs were replaced by `WF_ID`/`RESET_WF` env vars that default
    to unset (modules 05 and 08 exit 0 with a "not seeded" notice); the
    lab pages 01–02 describe the two-VM layout; `README.adoc` and this
    file were updated. Zero occurrences of the retired deployment's
    hostnames, image names, and credentials remain; the CVE workflows
    stay unseeded (open item 1).
14. **Lab build resumed on the live VMs; in-flight, blocked on the EDA
    Decision Environment.** `web1.lab`/`test1.lab` were registered to
    `satellite.lab` with the `RHEL10` activation key via new
    `setup-web1.sh`/`setup-test1.sh` (create `ansible` user, strip stale
    CDN identity, `hammer host-registration generate-command` over root
    ssh, insights upload); `main.yml` now includes `web1`/`test1`. REX
    (`uptime`) succeeded; Satellite reports RHSA-2026:88455/90449
    applicable; `Global Status: Error` is expected (security errata
    applicable). EDA has zero decision environments, projects, rulebooks,
    activations, credentials, or event streams — an EDA image must come
    from `registry.redhat.io` (needs Customer Portal credentials) or be
    built from `registry.access.redhat.com/ubi9` + PyPI. See
    `docs/lab-build-status.md` for the full state and resume checklist.
15. **EDA Decision Environment obtained (pull, not build).** On 2026-12-17
    `registry.redhat.io/ansible-automation-platform-27/de-supported-rhel9:latest`
    was pulled (714 MB) into `aap`'s rootless podman storage on `aap.lab`
    with a Red Hat registry service account, and registered in EDA as
    decision environment id 1 (org `Default` id 1, pull policy `always`).
    Auth for `aap` podman lives in its user auth store; no credential is
    in the repo. The DE registration is live state only — the
    `aap-2026-12-10` image predates it, so an AAP image rebuild must
    re-pull and re-register (or bake the DE into the rebuilt image).
    EDA API quirk: creating a decision environment requires
    `organization_id` in the POST body; `organization` is rejected. See
    `docs/lab-build-status.md`. (Superseded by entry 16 — the 2026-12-17
    image bakes the DE.)
16. **`aap-2026-12-17`: snapshot of the AAP VM with the EDA DE baked in;
    aap.lab is offline by policy.** On 2026-12-17 the live AAP VM was
    scrubbed for imaging: `/home/aap/aap-install/` deleted (it contained
    the subscription `manifest.zip` and `inventory-growth` with the
    registry service-account credentials in plaintext), registry
    `auth.json` deleted **except** the installer-mandated 2-byte `{}`
    stub the receptor container bind-mounts (deleting it breaks
    receptor.service at boot — found the hard way), the empty
    `receptor-layer` artifact auth.json removed, journals and rotated
    logs vacuumed, wtmp/btmp/lastlog truncated, `cloud-init clean
    --machine-id` done, and `subscription-manager unregister && clean`
    run (Insights was already off; AAP analytics gathering is disabled).
    The disk was imaged as `aap-2026-12-17`; a cold-boot validation VM
    passed: AAP healthy from scratch, receptor Up, EDA DE
    `de-supported-rhel9` id 1 present with `pull_policy: missing`, no
    credential material on disk, no RH registration, UI 200, from a
    different IP. **`aap.lab` is intended to have no internet access —
    ever; the image needs none.** Exported to
    `gs://rhdp_images/aap-2026-12-17.qcow2` (19.4 GiB, new object; library
    images are never overwritten) via the **native Daisy workflow**
    (`gcloud compute images export`, ~11 min — Daisy works here despite the
    old hang notes). `config/instances.yaml` points the
    `aap` VM at `aap-2026-12-17-v2`.

17. **Module 2 ("The environment") is wired and verified end to end.**
    `Satellite REX Events` EDA activation (id 1) matches
    `actions.remote_execution.run_host_job_succeeded`; job template
    `AO - Relay Satellite Event` (id 12, playbook `relay/relay.yml`,
    credential `AO - relay-bot`) mints a short-lived AO token via
    `client_credentials` and POSTs the event payload to AO's
    `self-healing-cve` webhook; the skeleton
    `Self-Healing Infrastructure Validation` workflow (id `524e5a6b-…`,
    published in the AO UI by the maintainer — AO's API cannot publish)
    runs job template 10 as its placeholder activity. Verified live
    2026-12-17: REX `uptime` → rule fired → relay job 64 successful →
    AO execution `ba059c5e` completed. Three provision-time lessons from
    the build, all now in `setup-ao.sh`/`setup-aap.sh`:
    (a) the EDA images ship `CONTROLLER_URL=default_controller_url`;
    every activation with controller actions fails at startup with
    `Terminating: Invalid controller url` until `CONTROLLER_URL` is set in
    `/home/aap/aap/eda/etc/settings.yaml` (before the `...` YAML
    document-end marker) and the EDA stack (daphne first — it serves the
    rulebook websocket — then api/web/workers) is restarted;
    (b) AAP/EDA project-sync EEs cannot see the host filesystem and
    cannot reach this VM (slirp host access broken by the `s0:c100,c200`
    MCS label on EE spawns), so the rulebook/relay content is cloned from
    a git daemon on **ao.lab** (port 9419, systemd unit
    `lab-seed-git-daemon.service`, content embedded in `setup-ao.sh` and
    kept byte-identical to `rulebooks/` and `relay/`);
    (c) the Satellite's default webhook payload template crashes on this
    Satellite (`Safemode::NoMethodError: undefined method '#id' for
    Actions::RemoteExecution::RunHostJob::Jail`); the lab uses the custom
    `Self-Healing Infrastructure - Payload` webhook template (id 253:
    `webhook id`, `event_name`, `job_invocation_id`).
    The AO service account is `relay-bot` (client_credentials, project
    `default`, expires 2027-06); the AAP credential `AO - relay-bot`
    holds its client secret. AO API caveats learned: no delete/publish
    for workflows, webhook trigger paths are globally unique across
    projects, workflow names are unique per project. The first broken
    skeleton workflow (`2ac88dc0-…`, `placeholder` node type) was
    undeletable via API; the maintainer deleted it in the AO UI. (Correction,
  2026-12-18: publish IS exposed in AO 2026.8 —
  `POST /api/v1/workflows/{id}/versions/{version}/publish` — verified live;
  see entry 25.)


18. **Provision-time race between clients and the Satellite caused
    registration to fail (`Couldn't find activation key 'RHEL10' (HTTP error
    code 404: Not Found)`); the client setup scripts now wait and retry.**
    Fresh provisions run all VMs' setup scripts concurrently; the RHEL 10
    clients booted and called the satellite before the Satellite could serve
    the activation key (Satellite services take several minutes to come up),
    while `setup-satellite.sh`'s hammer calls were all `|| true`, so a
    not-yet-ready Satellite was silently treated as done. Fix (v1):
    `setup-satellite.sh` now blocks until hammer answers **and** the RHEL10
    key is readable (verifying it exists, exit 1 otherwise), and the client
    scripts wait for the key over ssh and retry registration
    (5 attempts, 30 s backoff), then verify with
    `subscription-manager identity`. That still raced at provision time
    (client scripts ran concurrently with the Satellite's own startup), so
    the flow was redesigned (see entry 19): the Satellite SSHes into the
    clients and runs their setup script itself. Note: the client scripts
    were updated but NOT re-run on the live lab; the live clients were
    registered before this change.

19. **Client setup is driven from the Satellite (satellite-orchestrates).**
    Fresh provisions left web1/test1 unregistered when the client-side flow
    raced the Satellite (see entry 18). Now: `setup-satellite.sh` waits for
    hammer + the RHEL10 key, sets REX settings, verifies the key, then for
    each client (`web1.lab`, `test1.lab`) waits for root ssh, copies the
    staged `/tmp/setup-scripts/setup-client.sh` onto the client, and runs
    it there (log: `/tmp/setup-scripts/setup-<short>.log` on the client);
    any failure aborts the Satellite prep loudly. The client logic (ansible
    user, stale-identity strip, wait-for-key + retried registration +
    `subscription-manager identity` verify, insights/profile upload) lives
    in the single parameterized `setup-automation/setup-client.sh` (run it
    anytime by hand: `sh setup-client.sh web1`). `web1`/`test1` were removed
    from the `main.yml` provisioning loop; the play now only provisions
    `satellite`, `ao`, `aap`, and additionally stages `setup-client.sh` on
    the satellite. `setup-web1.sh`/`setup-test1.sh` were deleted as
    redundant copies. Verified live 2026-12-18 by running the orchestration
    on satellite.lab against a no-op stub of `setup-client.sh` (both clients
    reached and driven over ssh; clients untouched).

20. **Client registration simplified to the `rh1-lb2075c-sat-lightspeed`
    model.** The entry-19 design staged `setup-client.sh` onto the
    Satellite and SSHed it onto each client; that worked but it duplicated
    machinery. The lab now matches the reference
    (`rhpds/rh1-lb2075c-sat-lightspeed/setup-automation/setup-satellite.sh`):
    `hammer host-registration generate-command` is called ONCE on the
    Satellite and the same command is run on each client over ssh as
    `bash -c "$SAT_HOST_REGISTRATION_SCRIPT"`, per client prep (ansible
    user, stale-identity strip) before it, registration retry with
    `subscription-manager identity` verification after it.
    `setup-client.sh` and the per-client `setup-web1.sh`/`setup-test1.sh`
    are gone; `main.yml` provisions only `satellite`, `ao`, `aap` and no
    longer stages any client script. The Satellite readiness gates and the
    RHEL10-key verification are unchanged. Not re-run on the live lab
    (its clients are registered); verified on a no-op run with
    `CLIENTS=""` (readiness, key verification, registration-command
    generation all pass; the client-touching part needs a re-provision).

21. **Client registration moved from provision time to a per-module setup
    hook that runs before Module 1 loads.** The provisioning workload
    appeared hung because the Satellite registration ran inside it (the
    showroom worker waits for the workload, so the pod never became
    ready). Registration now lives in
    `runtime-automation/01-introduction/setup-satellite.sh`, a setup
    script the runner executes on `satellite.lab` before Module 1 loads
    (same pattern as `zt-satellite-advanced-topics`'
    `runtime-automation/<module>/setup-*.sh`): bounded hammer check, REX
    settings, RHEL10 activation key ensure+verify, client prep, one
    `hammer host-registration generate-command`, both clients registered,
    `subscription-manager identity` verify, insights/profile upload,
    ending with `hammer host list`. Module 1's Solve button is back to
    listing hosts. Provision-time `setup-satellite.sh` is a non-fatal,
    fast sanity check (no client ssh, no registration, no waiting). The
    module page notes the hosts register themselves. Idempotent
    (`--force`); safe to re-run on module reload.

22. **Client registration back at provision time, adapted from
    `rh1-lb2075d-sat-lightspeed-ansible`'s setup-satellite.sh (registration
    essentials).** The module-load setup hook proved wrong for this job —
    a Module 1 setup hook waiting for the Satellite blocked nothing
    productively and the provision still appeared hung; the registration
    belongs in provision like the reference lab. `setup-automation/
    setup-satellite.sh` now mirrors the reference: wait for hammer + the
    RHEL10 activation key, REX settings, delete+create the key (idempotent
    re-provisioning), prep each client (ansible user, stale-identity
    strip), one `hammer host-registration generate-command`,
    `ssh bash -c` to each client, `subscription-manager identity` verify,
    insights/profile upload. The runtime-automation/01-introduction
    setup hook was removed and the module page now says the hosts are
    registered at provision time. The reference's destructive reset lines
    (unregister Satellite from itself, webhook/cvemap/playbook seeding)
    are NOT carried over — they belong to that lab's module 3, not this
    one. Note: entry 21 is superseded by this; entry 20 (reference model)
    remains the basis for hammer invocation style.

23. **Provision-time registration streamlined again (`9e4c0e2`) to the
    bare reference form.** The entry-22 script — readiness wait, REX
    settings, delete+create of the RHEL10 key, client prep (ansible
    user, stale-identity strip), registration verification, insights and
    profile upload — was replaced by the minimal shape of
    `rh1-lb2075d-sat-lightspeed-ansible`: bare `hammer activation-key
    create`, one `hammer host-registration generate-command`,
    `ssh bash -c` to web1.lab and test1.lab, nothing else. Direct
    consequences if a fresh provision runs it as-is:
    (a) no hammer readiness gate — a Satellite still booting yields an
    empty/failed command and clients come up silently unregistered;
    (b) no identity strip — the stock RHEL 10.1 clients ship an expired
    CDN/RHSM identity, which makes `subscription-manager register` fail;
    (c) no insights/profile upload — Satellite's vulnerability/errata
    views (RHSA-2026:88455/90449 and the CVE demo story) stay empty;
    (d) the key create line errors non-fatally on re-provision where the
    RHEL10 key already exists (no `set -e`);
    (e) no `subscription-manager identity` check, so a failed
    registration is invisible until someone looks.
    If a fresh provision comes up unregistered, these are the first
    places to look; restoring wait + strip + verify + insights upload is
    a short change on top of the reference shape. Docs must not claim
    more safety than the script currently has.

24. **Measured: the bare 17-line script provisions the lab; the elaborate
    versions were over-engineering.** On 2026-12-18 the lab provisioned
    with `setup-satellite.sh` at its most minimal form — create the
    RHEL10 activation key, one `hammer host-registration generate-command`,
    `ssh bash -c` to each client — and both clients came up registered
    (web1.lab id 2, test1.lab id 3, recent check-ins). The earlier
    versions (93 then 118 lines) added readiness waits, retries,
    verification and uploads to guard against a provision-time race that
    does not manifest in this environment; the workload had completed all
    along. Lesson, recorded so it sticks: prefer the reference labs'
    minimalism; skip machinery until a failure actually happens; verify
    with a real provision. `AGENTS.md`'s working-style section carries
    the principle; `docs/lab-build-status.md` states what the script
    actually does.

25. **Module 2 runtime wiring is scripted in `runtime-automation/
    02-the-environment/` (setup-aap.sh / setup-ao.sh) and runs at module
    load.** The 2026-12-17 wiring was done by hand on the live VMs and did
    not survive the 2026-12-18 re-provision; fresh provisions came up with
    the base platform (registration, REX, AO→AAP integration, git seed,
    `CONTROLLER_URL`, seeded history wiped) but **no** webhook, EDA
    wiring, relay-bot, or skeleton workflow. Module 2 was therefore unusable
    until they were re-created. The two hooks recreate everything, split by
    host; the Satellite webhook is created from aap.lab via the Satellite
    REST API (no cross-host dependency/wait; option 2 from the design
    review). Design rules, all per the maintainer's directives and the
    "minimal complexity" section above: **no waits or polling** — single
    pass, fail loudly with "reload module 2" as the recovery (re-runs are
    idempotent no-ops); split per host, not one orchestrator; no changes to
    `setup-automation/` or the CVE content. Per-host scopes:
    * `setup-aap.sh` — controller project `self-healing-lab` (+sync), EDA
      project + rulebook registration, EDA credential `satellite-rex-events`
      (static lab credential), EDA event stream (ingest URL from the
      stream record), AYW token (gateway token + EDA's own awx-tokens
      registry — EDA's `awx_token_id` resolves against
      `/api/eda/v1/users/me/awx-tokens/`, **not** the gateway tokens id;
      EDA stores its own copy because the gateway token plaintext is shown
      only at creation), activation `Satellite REX Events` (DE id 1,
      `source_mappings` YAML-style string with `source_name`,
      `event_stream_id`, `event_stream_name`, `rulebook_hash` from
      `/api/eda/v1/rulebooks/{id}/sources/`), Satellite webhook template
      `Self-Healing Infrastructure - Payload` (`id 253`, `payload()` macro
      with `@object.job_invocation_id` — safe, unlike `@object.id`) and
      webhook `AAP EDA Webhook` (`actions.remote_execution.run_host_job_succeeded`).
    * `setup-ao.sh` — resolve (do not hard-code) the integration, managed
      credential, seeded job template 10 and the `default` project;
      `relay-bot` service account + client_credentials pair (180-day max
      lifetime); AAP credential type id 33 + credential `AO - relay-bot`
      (id 5); controller project ensures; **job template `AO - Relay
      Satellite Event` (id 12) with the credential associated via the
      `/credentials/` subresource** — this AAP version silently ignores
      `credentials` in the job-template create body; then the
      `Self-Healing Infrastructure Validation` skeleton workflow
      (`webhook_trigger`, `webhook_path: self-healing-cve`,
      `authorized_service_account_ids: [relay-bot]`, placeholder activity =
      job template 10) and **publish via API** — AO 2026.8 exposes
      `POST /api/v1/workflows/{id}/versions/{version}/publish`
      (`{"name":null,"change_description":null}`); verified live —
      workflow shows `is_enabled: true` + published version. This
      supersedes the entry 17 claim that publishing is UI-only.
    * `main.yml` — loop is now `satellite ao aap`; module 2 has no
      satellite-side script (hook is a clean no-op there).
    * Non-obvious API/layout lessons: `source_mappings` is a YAML-style
      string, not JSON; EDA project sync registers the rulebook (no rulebook
      before first sync); the gateway token plaintext is only returned at
      creation and EDA needs the token value registered in its own
      awx-tokens registry; AAP job template credentials are associated, not
      set, via the `/credentials/` subresource; unencoded spaces in query
      URLs return empty 400 bodies on these endpoints — filter name lists
      client-side.
    Verified live on 2026-12-18 after a fresh re-provision (aap.lab
    cold-booted 2026-12-18 17:03): REX `uptime` on web1.lab (invocation 3)
    → Satellite webhook `AAP EDA Webhook` fired → EDA activation
    `Satellite REX Events` rules_fired 3 → relay job template 12 run
    **successful** (job 39; jobs 36/38 kept as evidence of the
    credential-association bug) → AO execution `80b0aacc` of
    `Self-Healing Infrastructure Validation` **completed** via
    `webhook_trigger` → placeholder job template 10 run (job 40,
    successful). Re-running both hooks is a no-op *on an intact wiring*
    (verified ~17:35Z: rulebook 1, activation 1, stream 1, webhook 1).
    **The wiring was re-applied 2026-12-18 18:45Z with the relay job
    template missing; re-running `setup-ao.sh` at ~19:05Z re-created it
    (job template 12, credential id 5 re-associated, workflow `e30a8ec4-…`
    untouched). Re-verified end to end 19:09Z: REX invocation 2 → activation
    rules_fired 2 → relay job 36 successful → AO execution `96f248b6-…`
    completed → job 38 (job template 10) successful. See
    `docs/lab-build-status.md` "Current live state".**
    Out of scope (unchanged): the CVE remediation content (open item 1),
    modules 03–08 solve buttons beyond the module-2 wiring.

## Provision-time machinery (as of this writing)

`setup-automation/main.yml` adds `satellite`, `ao`, `aap`
to the inventory; per-host `setup-<host>.sh` runs as root on the target VM
via the bastion ansible-runner API (`BASTION_HOST/PORT/USER/PASSWORD`
env; SSH; `become: true`; output to `/tmp/setup-scripts/setup-<host>.log`).

- `setup-satellite.sh` — provision-time, deliberately bare (entry 23,
  commit `9e4c0e2`): create the RHEL10 activation key, one
  `hammer host-registration generate-command`,
  `ssh root@web1.lab` / `ssh root@test1.lab bash -c` it. No readiness
  wait, no client prep (ansible user, CDN identity strip), no insights
  upload, no registration verification. Registration at provision time
  assumes the Satellite is usable when the runner reaches it and the
  client images are stock — both unverified on fresh provisions; see
  entry 23 for the consequences and the minimal bits to restore.
- `setup-ao.sh` — waits for AO + AAP; allowlists `aap.lab` in the quadlets;
  recreates the API/worker containers only if the running pod lacks the env;
  logs into AO (`https://ao.lab/api/v1/auth/login`, static module-1 AO
  credential); finds the single `ansible_automation_platform` integration
  by type; PATCHes the managed credential to basic auth
  (`username=admin`, static module-1 AAP password) and the integration to
  `https://aap.lab` (IDs unchanged); POSTs `.../integrations/{id}/validate`;
  polls until `validation_status == "available"`; exits non-zero otherwise.
- `setup-aap.sh` — waits for AAP; finds host(s) named
  `host.containers.internal`; PATCHes `variables` to
  `ansible_connection: local`; verifies; then deletes all jobs and project
  updates (the stale seeded history) via the controller API — see decision
  11; exits non-zero on API failure or if any delete fails.

Runner notes: `main.yml` invokes scripts with `sh -x` (POSIX-ish; keep
scripts free of strict bashisms); scripts run with `become: true` as root;
the `ansible` user owns the Podman stack and its user manager needs
`XDG_RUNTIME_DIR=/run/user/<uid>`; `runuser -u ansible` dies if the cwd is
unreadable by `ansible` — scripts `cd /` first.

## Exceptions / do-not-touch list

- Never paste credentials, tokens, JWTs, or private keys into committed
  content. Lab image credentials are the exception by design (point 3 above).
- `content/modules/ROOT/pages/01-introduction.adoc` credentials are indexed
  by the lab instructions; changing them breaks every screenshot.
- `runtime-automation/*/solve-satellite.sh` and `runtime-automation/main.yml`
  — the CVE demo content they drive (workflow IDs `f50d0b2f-…`, `e87aed08-…`,
  approvals `approve_validation` / `approve_production`) is not seeded into
  the current images. Modules 05 and 08 exit 0 with a "not seeded" notice
  until `WF_ID`/`RESET_WF` are set or the content is seeded. Modules 04, 06,
  07 target `https://ao.lab` with the static module-1 AO credential and work
  once approvals/workflows exist. Do not re-add dead endpoint references;
  seed first.
- `content/modules/ROOT/pages/02-*…08-*.adoc` describe the intended
  closed-loop flow; the CVE workflows it references are not seeded yet.
  Pages 01–02 describe the two-VM layout. The modules are the product;
  rewrite them only as part of the migration, not ad hoc.
- `hosts: all:!localhost` in `main.yml` — adding a host to the loop wires it
  into provisioning; the `setup-<host>.sh` filename must match exactly.
- **Images in `gs://rhdp_images/` are never overwritten or replaced in
  place.** Every export goes to a new object name (date-stamped, e.g.
  `aap-2026-12-17.qcow2`); existing images are consumed by RHDP labs and
  must stay byte-identical.
- **Image exports use the native `gcloud compute images export` (Daisy)
  workflow.** The manual helper-VM/qemu-img fallback exists in
  `satellite-image-maintenance` because Daisy historically hung here, but
  do not use it without asking; retry Daisy on failure instead.
- AAP job template 10 (`ao-integration-demo`) and inventory 2 are seeded
  demo content; they exist to prove AO→AAP connectivity, nothing more.
- `ansible_connection: local` on that host is intentional, not a hack to
  hide a real failure — the CVE workflows don't use this inventory.

## Verification commands (known good, run on ao.lab)

```bash
# AO → AAP integration health (static module-1 AO credential)
OTOK=$(curl -sk -X POST https://ao.lab/api/v1/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"username":"admin","password":"OdnHKvNKsMwANglRdgRunoQY"}' | python3 -c 'import json,sys;print(json.load(sys.stdin)["access_token"])')
curl -sk -H "Authorization: Bearer $OTOK" https://ao.lab/api/v1/integrations
curl -sk -H "Authorization: Bearer $OTOK" https://ao.lab/api/v1/integrations/12e09fe8-abf3-4b59-8625-721d8be01c84/validate -X POST -d '{}' -H 'Content-Type: application/json'

# AAP job templates and jobs (static module-1 AAP credential)
curl -sk -u admin:NR0vllLwgbH0wFC3qH7ymuKj https://aap.lab/api/controller/v2/ping/
curl -sk -u admin:NR0vllLwgbH0wFC3qH7ymuKj https://aap.lab/api/controller/v2/job_templates/10/

# AO demo workflow (manual trigger)
curl -sk -H "Authorization: Bearer $OTOK" -H 'Content-Type: application/json' \
  -d '{"workflow_id":"469ad043-a321-4ed6-8379-bf550621c19c","trigger_node_id":"trigger_manual","input":{}}' \
  https://ao.lab/api/v1/executions
```

Observed good state on 2026-12-17: integration `AAP - aap.lab`
`validation_status: available`; AO execution `bafcfbc8-...` → AAP job 32
`successful`.

## Open items (in rough priority order)

1. **Seed the CVE demo content** in `aap-2026-12-17-v2` / `ao-2026-12-10`
   (the real CVE finder/gates/patch activities behind the `self-healing-cve`
   trigger of `Self-Healing Infrastructure Validation` — the skeleton and
   the whole event path are wired; the remediation itself is not. Also
   `CVE Demo Reset`, and the validation workflow for attendees).
2. **Seed `runtime-automation` against the seeded content** (set
   `WF_ID`/`RESET_WF` or hard-code them once seeded; verify the solve
   buttons; remove the "not seeded" notices in modules 05 and 08), and
   confirm the modules and tabs match the two-VM layout end to end.
   (Module 2's wiring is scripted and verified — see entry 25; the solve
   buttons for modules 03–07 work once the CVE content is seeded; 05 and 08
   still no-op until then.)
3. **Decide the AO→AAP credential strategy long-term** — basic auth in AO
   vs. AAP personal access tokens with documented expiry handling.
4. **Rotate the GitHub token** used for this session's pushes (it leaked in
   plaintext); scrub any lingering references if tooling rewrites are ever
   undertaken.
