# AWS VPC Peering - Private Network Connectivity

## Technical Design and Deployment Report

**AWS Region:** Asia Pacific (Mumbai), `ap-south-1`  
**Document date:** 30th October 2026  
**Deployment status:** The design and deployment instructions are prepared. Account-specific identifiers and execution evidence must be added after deployment.

## 1. Project overview

This project defines a private network connection between two Amazon Virtual Private Clouds (VPCs). VPC A contains a public bastion host and a private application instance. VPC B contains a second private application instance. A VPC peering connection allows the two application instances to exchange traffic through their private IPv4 addresses.

The design uses non-overlapping VPC CIDR ranges, explicit subnet-to-route-table associations, narrowly scoped security-group ingress rules and a bastion host for administration. VPC B has no Internet Gateway, and neither application instance receives a public IPv4 address.

## 2. Architecture

![AWS VPC peering architecture](architecture.png)

**Administration path:** administrator workstation -> bastion (`10.10.1.10`) -> App-A or App-B using SSH `ProxyJump`.

**Application path:** App-A (`10.10.2.10`) communicates with App-B (`10.20.1.10`) through the VPC peering connection.

The bastion opens a separate SSH connection to the target. Peering provides private routing between the VPCs; it does not provide VPC B with internet access through VPC A.

## 3. IP addressing plan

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

The VPC CIDRs do not overlap, and each subnet falls within its parent VPC range.

## 4. Routing design

![Route-flow design](route-flow.png)

Each route table retains its automatically created local route. After the peering connection becomes active, add the routes below.

| Route table | Subnet association | Destination | Target | Purpose |
|---|---|---|---|---|
| `ewb-rt-a-private` | `ewb-a-private` | `10.20.0.0/16` | VPC peering | App-A to VPC B |
| `ewb-rt-b-private` | `ewb-b-private` | `10.10.0.0/16` | VPC peering | Return path to VPC A |
| `ewb-rt-a-public` | `ewb-a-public` | `10.20.0.0/16` | VPC peering | Bastion to App-B |
| `ewb-rt-a-public` | `ewb-a-public` | `0.0.0.0/0` | `ewb-igw-a` | Bastion internet access |

The public route table needs a peering route because the bastion initiates the SSH session to App-B. The VPC B return route is essential; without it, replies cannot be routed back to VPC A.

## 5. Security design

![Security-group design](security-matrix.png)

| Security group | Inbound protocol | Source |
|---|---|---|
| `ewb-sg-bastion` | SSH / TCP 22 | Administrator public IPv4 `/32` |
| `ewb-sg-app-a` | SSH / TCP 22 | Bastion private IPv4 `10.10.1.10/32` |
| `ewb-sg-app-a` | ICMPv4 Echo Request | App-B `10.20.1.10/32` |
| `ewb-sg-app-b` | SSH / TCP 22 | Bastion private IPv4 `10.10.1.10/32` |
| `ewb-sg-app-b` | ICMPv4 Echo Request | App-A `10.10.2.10/32` |

The security groups are stateful. The lab uses the default network ACLs and leaves the default outbound allow rule in place. SSH and ICMP ingress are not opened to `0.0.0.0/0`.

## 6. Deployment approach

The CloudFormation template in `infrastructure/template.yaml` creates the two VPCs, three subnets, Internet Gateway, route tables and subnet associations, security groups, and three Amazon Linux 2023 EC2 instances. Supply the student name as `StudentName`; supported resources are tagged with `Project=EWB-VPC-Peering` and `Student=<student name>`. The key pair is created separately so the private key remains on the local workstation.

VPC peering is created after the baseline connectivity test. The PowerShell script `scripts/connect-vpcs.ps1` creates or reuses the VPC A-to-VPC B peering connection, accepts it when pending, waits for its status to become active, and adds the three peering routes.

The deployment uses a bastion in the public subnet and keeps App-A and App-B in private subnets without public IPv4 addresses.

## 7. Connectivity validation

![Validation sequence](validation-sequence.png)

Run the following commands on the actual EC2 instances and preserve the terminal output from the deployed environment.

**Baseline, from App-A before peering:**

```bash
ping -c 4 10.20.1.10
```

Expected behavior: no replies because no route to VPC B has been added yet.

**Forward path, from App-A after peering and routes:**

```bash
ping -c 4 10.20.1.10
```

Expected behavior: four replies and zero packet loss.

**Reverse path, from App-B after peering and routes:**

```bash
ping -c 4 10.10.2.10
```

Expected behavior: four replies and zero packet loss.

**Private SSH access, from the administrator workstation:**

```bash
ssh ewb-app-b
```

Expected behavior: a shell on App-B reached through the bastion using `ProxyJump`.

**Controlled failure:** temporarily remove only the App-B inbound ICMP Echo Request rule whose source is `10.10.2.10/32`. Repeat the forward ping from App-A; replies should stop. Restore the exact rule and repeat the ping; replies should resume. Keep the SSH rule unchanged.

These are validation procedures and expected outcomes, not captured execution results. Actual instance IDs, public IP address, peering ID and test output are generated by the AWS deployment and must be recorded from that environment.

## 8. Troubleshooting notes

- **Bastion SSH timeout:** verify the current public IPv4 `/32`, public subnet association and `0.0.0.0/0` route to the attached Internet Gateway.
- **App-A SSH failure:** verify the bastion source `/32`, key pair and `ec2-user` account.
- **App-B SSH failure:** verify the public route table's peering route, VPC B's return route and the App-B SSH source of `10.10.1.10/32`.
- **Ping failure after acceptance:** verify active peering status, both private route tables, the correct peering target and the destination ICMP ingress rule.
- **Peering creation failure:** check that all VPC CIDR blocks, including secondary CIDRs, do not overlap.

## 9. Cleanup

After saving the required execution records, delete the VPC peering connection first because it is created separately from the CloudFormation stack and can prevent VPC deletion. Run `scripts/cleanup-lab.ps1` from the repository root; it deletes the peering connection, deletes the stack, and checks for remaining resources tagged `Project=EWB-VPC-Peering`. Verify that the three EC2 instances and their EBS volumes are removed and no public IPv4 allocation remains. Remove the EC2 key pair and local PEM file separately only when they are no longer needed. Check AWS billing for any remaining usage because reporting can be delayed.

## 10. Key concepts demonstrated

- VPC peering connects two non-overlapping VPCs using private IPv4 routing.
- A working route requires both a forward path and a return path.
- Security groups control which inbound traffic is permitted at each instance.
- A bastion host provides controlled administration without assigning public IPv4 addresses to the application instances.
- VPC peering is non-transitive; an A-B peering connection does not automatically provide B-C connectivity.
- VPC B cannot use VPC A's Internet Gateway through VPC peering.

## 11. Deployment evidence status

The architecture, address plan, route design, security rules, deployment template, command sequence and cleanup procedure are documented. The AWS-generated resource IDs, Active peering screenshot, baseline and successful ping outputs, private SSH proof, controlled failure/recovery captures and cleanup confirmation must be collected from the account where the project is deployed. The requirement-by-requirement status is listed in `evidence/submission-status.md`.
