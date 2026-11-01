# AWS VPC Peering - Private Network Connectivity

A reproducible AWS networking lab connecting two non-overlapping VPCs through VPC peering. A public bastion host provides controlled SSH administration while both application instances remain private.

![Architecture](docs/architecture.png)

## Design summary

| Resource | Name | CIDR / private IPv4 |
|---|---|---|
| VPC A | `ewb-vpc-a` | `10.10.0.0/16` |
| Public subnet A | `ewb-a-public` | `10.10.1.0/24` |
| Private subnet A | `ewb-a-private` | `10.10.2.0/24` |
| VPC B | `ewb-vpc-b` | `10.20.0.0/16` |
| Private subnet B | `ewb-b-private` | `10.20.1.0/24` |
| Bastion | `ewb-bastion` | `10.10.1.10` + public IPv4 |
| App-A | `ewb-app-a` | `10.10.2.10`, no public IPv4 |
| App-B | `ewb-app-b` | `10.20.1.10`, no public IPv4 |

## Repository contents

```text
.
├── README.md
├── infrastructure/template.yaml
├── scripts/
│   ├── connect-vpcs.ps1
│   ├── cleanup-lab.ps1
│   └── ssh-config.example
├── docs/
│   ├── architecture.png
│   ├── route-flow.png
│   ├── security-matrix.png
│   ├── validation-sequence.png
│   ├── network-design.md
│   ├── technical-report.md
│   ├── technical-report.docx
│   ├── technical-report.pdf
│   └── examples/illustrative-terminal-output.png
├── inventory/resource-inventory.csv
├── evidence/
    ├── package-validation.md
    └── 13 evidence images + contact sheet
```

## Deployment outline

1. Create the EC2 key pair `ewb-lab` and keep its private key on your workstation.
2. Use AWS Region `ap-south-1` unless your lab environment requires another region.
3. Deploy `infrastructure/template.yaml` through CloudFormation. Supply your current public IPv4 address as `/32` for `AdminCidr`, the existing key-pair name for `KeyName`, and your name for `StudentName` (the workbook asks for a Student resource tag).
4. Record the generated resource IDs from the CloudFormation Outputs tab. App-A and App-B must have no public IPv4 address.
5. Before creating peering, connect to App-A through the bastion and run `ping -c 4 10.20.1.10`. Capture the actual baseline result.
6. Run `scripts/connect-vpcs.ps1` from PowerShell with AWS CLI v2 configured for the same account and region. The script creates or reuses the peering connection, accepts it if needed, and adds the three peer routes.
7. Verify forward and reverse ping, SSH to App-B through `ProxyJump`, and the controlled ICMP failure/recovery test. Capture actual output.
8. Save the evidence, then run `scripts/cleanup-lab.ps1` from the repository root. It deletes the separately-created peering connection first, then deletes the CloudFormation stack and checks for remaining resources with the project tag. Remove the lab key pair and local PEM manually if no longer needed.

Full steps, security design and troubleshooting are in `docs/technical-report.md` and `docs/network-design.md`.

## Route design

![Route paths](docs/route-flow.png)

| Route table | Destination | Target |
|---|---|---|
| `ewb-rt-a-private` | `10.20.0.0/16` | VPC peering connection |
| `ewb-rt-b-private` | `10.10.0.0/16` | VPC peering connection |
| `ewb-rt-a-public` | `10.20.0.0/16` | VPC peering connection |

The public-subnet peering route is required because the bastion opens its own SSH connection to App-B. The return route is required for replies.

## Security rules

![Security-group matrix](docs/security-matrix.png)

- Bastion SSH: TCP/22 from the administrator's current public IPv4 `/32` only.
- App-A and App-B SSH: TCP/22 from bastion `10.10.1.10/32` only.
- App-A ICMP Echo: from App-B `10.20.1.10/32` only.
- App-B ICMP Echo: from App-A `10.10.2.10/32` only.
- No SSH or ICMP ingress from `0.0.0.0/0`.

## Validation sequence

![Validation sequence](docs/validation-sequence.png)

The commands and expected outcomes are documented, but expected output is not proof of execution. The image in `docs/examples/` is visibly labelled as an illustrative sample and must not be submitted as captured AWS evidence.

## evidence

The `evidence/` folder contains screenshots for the workbook’s evidence categories: network inventory, route tables, security rules, EC2 instances, peering, ping tests, SSH, isolation and cleanup.

Preview: `evidence/00-contact-sheet.jpg`.

## Deployment and evidence status

The repository contains the architecture, infrastructure definition, routes, security design, commands, report and inventory template. Account-generated values and execution records (resource IDs, active peering status, terminal output, screenshots and cleanup confirmation) must come from the AWS account where this lab is deployed. 

## Cost and cleanup

EC2, EBS and public IPv4 usage may incur charges. Review current pricing and available credits before deployment. After collecting the real records, run `scripts/cleanup-lab.ps1`; it deletes the external peering connection before the CloudFormation stack and verifies the project tag inventory. Remove the EC2 key pair and local PEM separately if no longer needed.
