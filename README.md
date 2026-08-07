# runpod-storage

Long-term persistent storage on RunPod: a network volume that outlives any pod,
reachable from this box over an S3-compatible API without renting a GPU.

**Volume:** `deathstar-store` / `xj99gspflk`
**Datacenter:** `EU-RO-1` (Romania)
**Size:** 100 GB
**Created:** 2026-08-07

## Why this shape

**Persistent means independent of compute.** A network volume is not a pod disk.
Data survives pod termination and serverless workers scaling to zero, and can be
read and written with no pod running at all. That is what makes it a foundation
rather than scratch space.

**EU-RO-1, chosen on GPU availability and data residency.** A volume can only be
attached to pods in its own datacenter, so the datacenter choice is really a
choice about which GPUs are reachable. Of the 18 storage-capable datacenters,
EU-RO-1 had the widest availability at creation time:

> RTX 4090, A100-SXM4-80GB, RTX PRO 6000 Blackwell Server Edition,
> RTX PRO 4500/4000 Blackwell, RTX 4000 Ada, RTX 2000 Ada, L4

EUR-IS-1 (Iceland) was the runner-up with six. Both are EU, which keeps client
data inside the EU rather than moving it to a US region, and both are close to
Barcelona for upload latency.

**100 GB, deliberately small.** RunPod can increase a volume but **cannot shrink
one**, so the only safe direction to be wrong is small. Growing is one command
and takes effect immediately.

## Cost

Published standard-tier rates: **$0.07/GB/month** to 1 TB, **$0.05/GB/month**
beyond. Billing runs while the volume exists, attached or not.

| Size | Per month | Per year |
|---|---|---|
| 100 GB (current) | $7.00 | $84.00 |
| 500 GB | $35.00 | $420.00 |
| 1 TB | $71.68 | $860.16 |
| 2 TB | $122.88 | $1,474.56 |

`bin/rp-admin cost` recomputes this from the live volume size rather than from
this table. `bin/rp-admin balance` shows account credit and current burn.

## Credentials

Both live in `pass`, never on disk:

| Secret | What it is |
|---|---|
| `runpod/api-key` | `rpa_…` account API key. Creates and deletes **pods** as well as volumes, so treat it as the account root credential. |
| `runpod/s3-key` | `rps_…` S3 secret access key. Data-plane only. |

The S3 **Access Key ID is the RunPod user id**, `user_33f96TehUlBOWWFUNoRErNC7Pwu`,
which is an identifier rather than a secret and is checked into the scripts. This
trips people up: the `rps_` value is the *secret*, not the key id.

Both keys were pasted into a terminal session on 2026-08-07, so they are in shell
history. Rotate them at some point from the RunPod console Settings page.

## Use

```sh
./setup.sh                      # one-time: venv with the AWS CLI
bin/rp ls vol:                  # list the volume
bin/rp cp ./model.safetensors vol:models/
bin/rp sync ./datasets vol:datasets/
bin/rp rm vol:scratch/ --recursive

bin/rp-admin show               # volume metadata
bin/rp-admin cost               # $/month at the current size
bin/rp-admin grow 500           # resize up; refuses to "shrink"
bin/rp-admin balance            # credit and burn rate
```

`vol:` expands to `s3://xj99gspflk/`. Everything after the subcommand is passed
through to `aws s3`, so any AWS CLI flag works.

Connection parameters, if you need them by hand:

| | |
|---|---|
| Endpoint | `https://s3api-eu-ro-1.runpod.io` |
| Region | `EU-RO-1` (uppercase; the endpoint host is lowercase) |
| Bucket | `xj99gspflk`, the volume id |
| Addressing | path-style; virtual-host style does not resolve |

## Why not rclone

rclone is installed on this box and is the obvious tool for sync, but **it does
not work against this endpoint**. Every attempt returns:

```
SignatureDoesNotMatch: Unable to authenticate request:
signature does not match any shared API key for specified user ID
```

Tested and ruled out, so nobody repeats it: providers `Other`, `Minio`, `Ceph`
and `AWS`; `--s3-disable-checksum`; `--s3-v2-auth`; `force_path_style` on and
off; region in both cases. All twelve combinations fail. The same credentials,
endpoint and bucket succeed immediately through boto3 and the AWS CLI, which is
also what RunPod's own documentation uses, so this is an rclone signing
incompatibility rather than a credential or configuration problem.

One separate trap worth recording: rclone's inline connection-string syntax
(`:s3,endpoint=https://…:`) silently mangles the URL, because it splits on `:`
and reports ``Custom endpoint `https` was not a valid URI``. Use environment
variables or a config entry if you ever retest.

## Verified on creation day

Run end to end against the live volume from this host:

- Volume created, `HTTP 201`, and visible in `GET /v1/networkvolumes`
- Upload, `ls --recursive`, read-back of contents, recursive `sync` of a nested
  directory, and recursive `rm`
- Volume left empty afterwards

## It is a filesystem, not an object store

The S3 API is a façade over a real filesystem, and the difference leaks in a way
that will confuse anyone treating it as S3:

- `aws s3 rm --recursive` deletes the objects but leaves the **directories**.
  `list-objects-v2` then reports no contents while `ls` still shows
  `PRE _smoke/`, which looks like a caching bug and is not one.
- Removing a directory needs `delete-object` on the key **with a trailing
  slash**, and it fails with `InvalidArgument: directory not empty` unless it is
  already empty, so nested trees must be removed **bottom-up**.

```sh
aws s3api delete-object --bucket xj99gspflk --key "path/sub/" --endpoint-url "$EP"
aws s3api delete-object --bucket xj99gspflk --key "path/"     --endpoint-url "$EP"
```

The upside of the same property: a pod sees ordinary directories at
`/workspace`, so anything written here is directly usable by training code
without an S3 client.

## Billing, confirmed against the account

`rp-admin balance` reported a burn of **$0.0100/hr** immediately after the volume
was created, against $118.60 of credit. 100 GB at $0.07/GB/month is $7.00/month,
or $0.0096/hr, so the metered rate matches the published one. The estimate in the
cost table is not a guess.

## Attaching it to a pod

The part that constrains everything else: **a network volume must be attached at
pod creation and cannot be attached or detached later without deleting the pod.**
It replaces the pod's default disk and mounts at `/workspace`. So the volume is
the durable thing and pods are disposable around it, which is the intended shape
here.

Pods must be in `EU-RO-1` to see it. Nothing is provisioned yet: the account has
no pods, endpoints or templates.

## Not yet decided

- What actually lives here. Model weights and datasets are the obvious first
  tenants, being large, slow to re-download, and not sensitive.
- Whether client data belongs on it at all. This is third-party infrastructure
  in the EU; the PHI-bearing material is out of scope until that is decided
  deliberately rather than by drift.
- Whether it also becomes the offsite copy for anything currently on
  `/mnt/projects`, which is a different question from GPU scratch space and
  should not be answered by accident.
