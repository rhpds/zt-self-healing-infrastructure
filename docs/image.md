= SNO lab image (RETIRED)

NOTE: this document is the historical record of the retired `sno-*` lab
images and their closed-loop build. The lab no longer deploys a SNO; see
`README.adoc` for the current two-VM layout (`aap-2026-12-10`, `ao-2026-12-10`).

= SNO lab image

Built from the live automation-orchestrator SNO (`sno-9kpdb-master-0`,
OpenShift 4.22.18, AAP 2.7, Automation Orchestrator 2026.8) in GCP project
`tmm-instruqt-11-26-2021`. Lineage (all in that project):

* `sno-boot-2026-12-02` - first image from the cleanly stopped node (three
  disks: boot + two Postgres PVCs). DEPRECATED: not offline-bootable.
* `sno-boot-offline-2026-12-02`, `sno-boot-self-healing-2026-12-02` - boot
  VERIFIED offline in an isolated network with all egress denied.
  DEPRECATED. Storage for the PVCs at that stage was still GCP PD CSI.
* `sno-boot-self-healing-lab-2026-12-02` (v4) - databases folded onto the
  boot disk as hostPath PVs; the AAP/Orchestrator Postgres PVCs are baked
  into the boot disk. DEPRECATED.
* `sno-boot-self-healing-lab-v5-2026-12-02` - v4 + `lab-ingress-dnat.service`
  (nftables DNAT eth0:80/443 -> router ClusterIP 172.31.188.191) +
  `/etc/lab-ingress-dnat.nft`. Verified from a second VM in the same VPC:
  AAP, Automation Orchestrator and the console all serve HTTP 200.
  DEPRECATED.
* `sno-boot-self-healing-lab-v6-2026-12-02` - v5 + three short-host OpenShift
  Routes (`aap`, `orchestrator`, `console`) for the showroom gateway.
  Verified end to end through the route (Console 200, AAP 200, AO 200, ping 200).
  DEPRECATED.
* `sno-self-healing-2026-12-04` - v6 + rotated credentials: AAP admin
  `admin`/`redhat1234`, Automation Orchestrator admin `admin`/`redhat1234!Red`
  (AO enforces 14+ chars and 3 character classes). Verified again on the
  rebuilt image: node Ready, AAP token auth HTTP 201, AO login HTTP 200.
  **Current.**

`gs://rhdp_images/sno-self-healing-2026-12-04.qcow2` is the export of the
current image for the RHDP image library.

The credential values above are the lab image's baked credentials. They are
public in the lab content by design; they must not be used for the live
automation-orchestrator demo instance.

== Verification gates performed

. RHCOS boots; node registers Ready; all 34 cluster operators Available.
. AAP 2.7 pods (gateway, controller, EDA, event-stream) and Automation
  Orchestrator pods (backend, workers, temporal, UI, operator) all Running
  with zero external network access.
. Databases intact after the CSI->hostPath migration: 6 AO workflows
  (incl. **Self-Healing Infrastructure Validation** and **CVE Demo Reset**),
  1500+ executions, AAP credentials/projects/execution environments.
. Verified end to end through the route: OpenShift Console 200, AAP 200,
  Automation Orchestrator 200, AAP controller ping 200.
. Verified again on the v6 image after the route change: same results.
. Verified again on the 2026-12-04 image after credential rotation
  (AAP token 201 with `admin:redhat1234`; AO login 200 with `admin:redhat1234!Red`).

== Boot recipe

The disk contains everything; boot it standalone. no extra disks.

[source,bash]
----
gcloud compute instances create sno-clone \
  --image=sno-self-healing-2026-12-04 \
  --machine-type=e2-standard-16 --zone=us-central1-a \
  --network=default --no-address \
  --service-account=<dedicated SA> --scopes=cloud-platform
----

Give the instance a throwaway, role-less service account. A cluster with an
identity-tagged service account can re-program objects in the project
(load balancers, firewall rules); the lab image deliberately ships none.

== Gotchas baked into the image

. `/etc/hosts`: `api-int.sno.tmm.lab` -> `127.0.0.1` (the node serves its own
   API); the public zone `tmm.lab` is undelegated, so the node cannot resolve
   it through any DNS it can reach.
. `imagePullPolicy: Always` on several operator deployments and the OLM
   marketplace catalog pods forces re-pulls and breaks offline boot; those
   are patched to `IfNotPresent` (the parent operators may flip the gateway
   and metrics-service operators back; they keep running from the patched
   ReplicaSet either way).
. Insights runtime-extractor DaemonSet and the marketplace catalog sources
   are `Always` by operator design and expected to fail offline; they are
   not used by the lab.
. GCP PD CSI driver cannot attach its volumes here (the node identity is
   tied to the old instance), which is why the databases live on the boot
   disk. If you boot this image on GCP anyway and attach the PVCs remember
   to use the PV disk names as `deviceName` (e.g. `pvc-69b513e1-...`).
. The node registers as `sno-9kpdb-master-0`; keep the hostname (it is what
   the cluster certificates and OpenShift machine API expect).
. `lab-ingress-dnat.service` maps eth0:80/443 to the router ClusterIP.
   Without it, Satellite cannot reach the EDA webhook.
. The AAP relay job template points at `webhook_path: self-healing-cve`
   (the lab trigger path), not the demo instance's path.

== Deleting the leftovers

Everything lives in `tmm-instruqt-11-26-2021`. Leftovers to remove when
finished: the images above, the `self-healing-lab` VPC, firewall rules,
`self-healing-clone-sa` (compute.viewer), the `pvc-clone-*` data disks, and
the `sno-clone-lab` DNS zone.
