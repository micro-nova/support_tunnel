# Plan: cut the support tunnel's idle cost

**Status: proposal for review. Nothing in this plan has been applied.** Steve or Lincoln, please review it before any step runs. Every step below is a separate change with its own check and rollback, and steps run one at a time.

Drafted 2026-12-04 by Jason Gorski with Claude Code, from a read-only look at the Google Cloud project `calm-brook-406621` ("Amplipi") and this repo.

## Why

The support tunnel is used a few times a year: the Google Cloud audit logs show three tunnel servers in the last 13 months (two on 2026-10-08, one on 2026-11-11). But the API and the network around it run 24/7. The goal is to keep the "Request support tunnel" button working on every unit already sold, and to stop paying for idle infrastructure.

Already done outside this plan (2026-12-04):

- The old Hugo blogs' load balancers, certificates and buckets are deleted. They had no traffic; their addresses redirect to www.micro-nova.com through Cloudflare.
- The leftover tunnel server `support-tunnel-42b44473-…` from 2026-11-11 is deleted. Steve confirmed its session had concluded but wasn't garbage-collected. It was deleted with `gcloud compute instances delete`, which is what `destroy_ts_resources` does. Its disk was set to auto-delete and its IP was ephemeral.

Out of scope: the buckets `amplipi-img` (OS images people download) and `amplipi-deb` (AmpliPi 0.3.0 to 0.4.11 download the LMS and squeezelite packages from it during install and update). Both stay.

## Before anything else: a pending customer request

A unit at 60.234.228.88 (Auckland, New Zealand) requested a tunnel at 2026-11-30 23:34 UTC (`POST /v1/device/tunnel/request`). It has polled `GET /v1/device/tunnel/details` every 5 minutes since. Nobody has approved it, and it expires 14 days after the request, around 2026-12-14. Check the support inbox for a matching request and handle it first. Don't stop the database (step 3) while any request is pending.

## What runs now, and roughly what it costs

These figures are estimates from Google's list prices; nobody has read them off the bill yet. Check **Billing → Reports**, grouped by SKU, for the real split before and after.

| Piece | Resources | ~$/month |
|---|---|---|
| Global load balancer for the API | forwarding rule `api-forwarding-rule-prod` (34.49.21.195), target proxy, URL map, backend service, serverless NEG, certificate map and certificate | ~18. Google bills a minimum for the first 5 forwarding rules in the project, so the cost only goes away when the **last** rule goes (see step 2). |
| Cloud SQL `api-prod` | MySQL 8.0, `db-f1-micro`, 10 GB SSD, private IP only, no backups | ~8 to run, ~2 for storage |
| Cloud NAT `nat-prod` on `router-prod` | auto-allocated IP 34.55.93.93 | ~4 |
| Cloud Run `api-prod` | scales to zero | ~0 |
| Stats collector test setup | Cloud Run `stat-collector-api-dev`, forwarding rule `stat-collector-api-forwarding-rule-dev` (34.8.151.220), its proxy, URL map, backend service, NEG, certificate, network `stat-collector-dev` with `router-stat-dev`/`nat-dev`, Artifact Registry repo, secrets `jwt-secret-dev` and `stat-collector-admin-token-dev`, Cloud DNS zones `dev.gcp.amplipi.com` and `stat-collector.gcp.amplipi.com` (the latter in project `amplipi-stat-collector`) | shares the load balancer minimum above |
| Cloud DNS zones | `gcp`, `prod`, `dev` (+ `dev`, `stat-collector` in `amplipi-stat-collector`) | ~1 |

Target after this plan: **about $3–5/month idle** (DB storage, DNS zones, small buckets and registries), plus a few dollars during a session.

## Where the infrastructure is defined

- `opentofu/` defines all of the prod API stack above, **except** the stats collector.
- **The prod state is in the bucket `amplipi-support-tunnel-tf-state-test`** (`default.tfstate`, serial 411, last written 2024-11-12; it references the `prod` zone and `*-prod` resources). The bucket's name says "test", but the contents are prod. `amplipi-support-tunnel-tf-state-dev` holds a near-empty dev state.
- The stats collector isn't in either state file. Steve created its Cloud Run service on 2024-11-12. Where is its code? If it has tofu state somewhere, use it to remove it; otherwise remove it by hand (step 2).

So every change to the prod stack goes through `opentofu/`: edit, `tofu plan`, review, `tofu apply`. Changing these resources by hand in the console would leave the state out of date.

## Steps

### 0. Make sure tofu matches reality (no changes)

1. Set up per `opentofu/README.md`, with `bucket = "amplipi-support-tunnel-tf-state-test"` in `backend.tfvars` and `TF_VAR_env=prod`. Set `TF_VAR_domain` and `TF_VAR_trusted_domain` to the values used before. **Open question:** who knows them? `domain` is probably `gcp.amplipi.com`.
2. Run `tofu plan` on `main`. **Expect: no changes.** If the plan shows drift, stop and work out why before going further.

### 1. Serve the API without the load balancer

The units call `https://support-tunnel.prod.gcp.amplipi.com/v1/` (the default in `device/cli.py`). Keep that address, and serve it with a Cloud Run domain mapping instead of a global load balancer. Domain mappings are free.

Changes in `opentofu/`:

- `api.tf`: set the Cloud Run service's `ingress` to `INGRESS_TRAFFIC_ALL`. Add a `google_cloud_run_domain_mapping` for `support-tunnel.prod.gcp.amplipi.com` that points at `api-prod`. Remove the serverless NEG and the backend service.
- `lb.tf`: remove the target HTTPS proxy, URL map, forwarding rule and the two LB firewall rules.
- `cert.tf`: remove the certificate, DNS authorization, certificate map and map entry, and the `_acme-challenge` CNAME. The domain mapping gets its own Google-managed certificate.
- `dns.tf`: replace the `A` record (the LB's IP) with the records the domain mapping asks for, normally `CNAME ghs.googlehosted.com.`.
- `vpc.tf`: the proxy-only subnet `l7-ilb-proxy-subnet` was only for the load balancer, so remove it too.

Things to know:

- **Domain verification:** Google requires the account that creates the mapping to have verified ownership of the domain (`amplipi.com` or `gcp.amplipi.com`) in Google Search Console. Check this first.
- **Downtime:** the certificate for the mapping can take from 15 minutes to a few hours to issue, and the API is unreachable until it does. Do this when no request is pending.
- **Exposure:** the LB has no Cloud Armor policy or IAP today (checked), so moving to direct ingress adds nothing in front of the API. Devices authenticate with their JWT, and admins with the bearer token from Secret Manager. The service's `*.run.app` URL also becomes reachable, behind the same auth.
- **Fallback** if domain mappings are blocked: serve the address through Cloudflare, which already manages `amplipi.com`. That needs a small Worker proxy and moving `support-tunnel.prod.gcp` out of the Google-delegated `gcp` zone, so it's more work. Discuss first.

Check: `curl -sI https://support-tunnel.prod.gcp.amplipi.com/v1/device/tunnel/details` returns 401, as it does today (auth required; a TLS error or 404 means something is wrong). Then run a real session from a test unit: request, `fab create`, `fab connect`, `fab stop`.

Rollback: revert the commit and `tofu apply`. The load balancer comes back, with a new IP, and the `A` record follows it.

### 2. Remove the stats collector test setup

Confirm nobody uses it (Lincoln, Steve?). Then delete everything listed in the table above, with its own tofu if it exists, or by hand in this order: forwarding rule, target proxy, URL map, backend service, NEG, certificate map entry, map, certificate, DNS authorization, Cloud Run service, Artifact Registry repo, secrets, `nat-dev`, `router-stat-dev`, network `stat-collector-dev`, then the DNS zones. If the project `amplipi-stat-collector` then holds only the empty `stat-collection` bucket and DNS, delete it too, and remove the `stat-collector.gcp.amplipi.com` delegation from the `gcp` zone.

This removes the last forwarding rule, which is what makes step 1's saving real.

Rollback: none needed if nothing used it. Its image is in Artifact Registry until the repo is deleted, so keep the repo for a month if unsure.

### 3. Stop the database between sessions

- Stop: `gcloud sql instances patch api-prod --activation-policy=NEVER --project calm-brook-406621`
- Start: `gcloud sql instances patch api-prod --activation-policy=ALWAYS --project calm-brook-406621` (a couple of minutes)

In `opentofu/sql.tf`, add `activation_policy` to `lifecycle { ignore_changes = [...] }` on the instance. Otherwise the next `tofu apply` would quietly start it again.

What changes: while the database is stopped, the API can't serve requests. A customer pressing "Request support tunnel" gets an error. So the support flow becomes: start the DB first, *then* ask the customer to press the button. **Steve: what does the updater UI show the customer when the request fails? Is it clear enough, or should the message change?** Units that already hold a pending request will log errors on their 5-minute poll until the DB is back. That's harmless, but another reason not to stop it while one is pending.

Rollback: set the policy back to `ALWAYS`.

### 4. Remove Cloud NAT for prod

`nat-prod` looks unused. Tunnel servers get their own external IP (`_create_ts_network_interfaces` in `admin/cloud.py` adds an access config). Cloud Run sends only private ranges through the VPC (`vpc-access-egress: private-ranges-only`), and Cloud SQL is reached by private IP. Nothing else runs in the `support-tunnel-prod` network.

Change: remove `google_compute_router_nat.nat` (and `google_compute_router.router`, if nothing else uses it) from `opentofu/vpc.tf`. **Steve/Lincoln: was the NAT added for a reason not visible in the code?**

Check: a full test session after the change.

Rollback: revert and `tofu apply`.

### 5. Write the runbook

Add `docs/running-a-session.md`: Google login with 2FA and OS Login key setup, starting the DB, approving with `fab create`, `fab connect`, closing with `fab stop`, running `fab gc` afterwards (so no server is left running, as happened on 2026-11-11), and stopping the DB. Steve to review, since he has run the recent sessions.

### 6. Watch the bill

After a full month, compare Billing → Reports (by SKU) with the month before. Expected: the load balancer, Cloud SQL compute and NAT lines gone or near zero.

## Later, optionally

Replace the tunnel with Tailscale (free at our scale). That needs an AmpliPi release that sets up Tailscale when the customer opts in. Units that never update would keep a button that no longer works, so it's a separate decision. Once done, the whole API stack here could go.
