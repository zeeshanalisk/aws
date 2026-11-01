# Network design

## Address plan

| Resource | CIDR / IPv4 | Purpose |
|---|---|---|
| VPC A | `10.10.0.0/16` | Bastion and App-A |
| Public subnet A | `10.10.1.0/24` | Bastion access |
| Private subnet A | `10.10.2.0/24` | App-A |
| VPC B | `10.20.0.0/16` | App-B workload |
| Private subnet B | `10.20.1.0/24` | App-B |

The VPC CIDRs are non-overlapping. Each subnet is contained in its parent VPC range.

## Route tables

| Route table | Destination | Target | Explanation |
|---|---|---|---|
| `ewb-rt-a-public` | `10.10.0.0/16` | local | VPC A internal traffic |
| `ewb-rt-a-public` | `0.0.0.0/0` | `ewb-igw-a` | Bastion internet access |
| `ewb-rt-a-public` | `10.20.0.0/16` | VPC peering | Bastion to App-B |
| `ewb-rt-a-private` | `10.10.0.0/16` | local | VPC A internal traffic |
| `ewb-rt-a-private` | `10.20.0.0/16` | VPC peering | App-A to App-B |
| `ewb-rt-b-private` | `10.20.0.0/16` | local | VPC B internal traffic |
| `ewb-rt-b-private` | `10.10.0.0/16` | VPC peering | Return path to VPC A |

The peering route is added after the peering connection is accepted and active. The three route tables are explicitly associated with their matching subnets.

## Security-group ingress

| Security group | Protocol / port | Source |
|---|---|---|
| `ewb-sg-bastion` | SSH / TCP 22 | Administrator public IPv4 `/32` |
| `ewb-sg-app-a` | SSH / TCP 22 | `10.10.1.10/32` |
| `ewb-sg-app-a` | ICMPv4 Echo Request | `10.20.1.10/32` |
| `ewb-sg-app-b` | SSH / TCP 22 | `10.10.1.10/32` |
| `ewb-sg-app-b` | ICMPv4 Echo Request | `10.10.2.10/32` |

The lab uses the default network ACLs and stateful security groups. Outbound rules are left at their default allow-all setting for this controlled exercise.

## Traffic paths

**Administration:** workstation → bastion public IPv4 → private application instance. `ProxyJump` makes the bastion initiate a separate SSH connection to the destination.

**Application traffic:** App-A `10.10.2.10` ↔ peering connection ↔ App-B `10.20.1.10`. Both VPCs need matching routes, and the destination security group must allow the inbound protocol.

## Design constraints

- VPC peering is one-to-one and non-transitive.
- Peered VPC CIDR ranges must not overlap.
- VPC peering does not provide internet transit through the other VPC's Internet Gateway.
- App-A and App-B do not receive public IPv4 addresses.

## Resource tags

Apply `Project=EWB-VPC-Peering` and `Student=<student name>` to the supported lab resources. The CloudFormation template applies both tags to the VPCs, subnets, Internet Gateway, route tables, security groups and EC2 instances. The peering script applies the same tags to the VPC peering connection.
