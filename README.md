

# Week 2 Day 4 — RDS + Auto Scaling Group + ALB + Route 53 + HTTPS

## Overview

This project takes a simple Flask application from a single-server setup and rebuilds it into a production-style AWS architecture.

The final system uses private EC2 instances managed by an Auto Scaling Group, a private PostgreSQL RDS database, an internet-facing Application Load Balancer, Route 53 DNS, and an ACM-issued TLS certificate for HTTPS.

This lab was not only about building infrastructure. It was about learning how real cloud systems fail, how to debug them, and how the different AWS layers work together.

Instead of running everything on a single server, the system is split into layers:

Application layer (EC2 + ASG)
Load balancing layer (ALB)
Database layer (RDS)
DNS layer (Route 53)
Security layer (Security Groups + private networking)
Encryption layer (ACM + HTTPS)

---

The architecture includes a custom VPC, public and private subnets across two Availability Zones, an Internet Gateway, NAT Gateway, bastion host, private EC2 instance, IAM role-based S3 access, S3 Gateway VPC Endpoint, and AWS Systems Manager Session Manager.

## Final Architecture

```text
                                Users (HTTPS)
                                      │
                                      ▼
                            app.<yourdomain>.com
                                      │
                                  Route 53
                                  (A record alias)
                                      │
                                      ▼
                  ┌──────────────────────────────────────────┐
                  │   Application Load Balancer (internet)    │
                  │   Listeners: 80 → redirect, 443 → TG      │
                  │   Cert from ACM, security group: 80/443   │
                  └──────────────────┬───────────────────────┘
                                      │
                              Target Group (port 8000)
                                      │
                ┌─────────────────────┴─────────────────────┐
                │                                           │
                ▼                                           ▼
        ┌──────────────┐                            ┌──────────────┐
        │  EC2 (priv-1)│                            │  EC2 (priv-2)│
        │  app:8000    │                            │  app:8000    │
        │  ASG-managed │                            │  ASG-managed │
        └──────┬───────┘                            └──────┬───────┘
               │                                           │
               └──────────────────┬────────────────────────┘
                                  │
                                  ▼
                           NAT Gateway (for git clone, yum install)
                                  │
                          ┌───────┴───────┐
                          │               │
                          ▼               ▼
                   ┌──────────────┐  ┌──────────────┐
                   │  PostgreSQL  │  │  S3 Bucket   │
                   │  RDS (priv)  │  │  (Day 2      │
                   │  port 5432   │  │   backup)    │
                   └──────────────┘  └──────────────┘

In my implementation, the final public domain was:

https://www.devvie.se
Technologies Used
AWS VPC
Public and private subnets
Internet Gateway
NAT Gateway
Security Groups
Amazon RDS PostgreSQL
Amazon S3
Bastion EC2 host
EC2 Launch Template
Auto Scaling Group
Application Load Balancer
Target Groups
Route 53
AWS Certificate Manager
Flask
Gunicorn
SQLAlchemy
PostgreSQL
Learning Objectives

By completing this lab, I learned how to:

Move a database from local EC2 PostgreSQL to managed RDS
Restore a PostgreSQL backup from S3 into RDS
Keep databases private inside a VPC
Use a bastion host to access private resources
Create EC2 instances automatically with Launch Templates
Use user_data to bootstrap app servers
Debug failed startup scripts using logs
Attach ASG-managed instances to a Target Group
Use an ALB to route public traffic to private EC2 instances
Use health checks correctly
Configure Route 53 DNS records
Validate ACM certificates using DNS
Serve the app over HTTPS with a browser padlock
Understand real-world DNS caching and propagation issues
Part 1 — RDS Architecture Decisions

Before creating the database, I studied the different RDS architecture options.

Single-AZ

Single-AZ means the database runs in one Availability Zone. It is cheaper and simpler, but it does not provide automatic failover to another AZ.

This is good for small personal projects, blogs, test environments, and low-criticality applications.

Example:

Personal blog with 200 visits/day → Single-AZ
Multi-AZ Standby

Multi-AZ standby means AWS keeps a standby copy of the database in another AZ. The standby is not normally used for reads. It exists for failover.

This is good when uptime matters more than read scaling.

Example:

Hospital scheduling app → Multi-AZ standby
Multi-AZ Cluster

A Multi-AZ cluster usually has one writer and multiple readers. This is useful when the app is read-heavy and needs better availability and read performance.

Example:

E-commerce site with high read traffic → Multi-AZ cluster
Aurora Serverless

Aurora Serverless automatically scales capacity up and down. It is useful for apps that are idle most of the day but occasionally need database capacity.

Example:

Internal reporting tool used 30 minutes/day → Aurora Serverless
Sharding

For a Discord-like product needing millions of small databases, regular RDS is the wrong answer. Sharding is usually required.

Sharding means splitting data across multiple database instances based on application logic. For example, users from one region or tenant may live on one shard, and others on another shard.

Sharding is usually done at the application layer because the app understands the data model and access patterns better than infrastructure alone.

Part 2 — Create the RDS Instance
Purpose

The goal of Part 2 was to create a managed PostgreSQL database that runs privately inside the VPC.

Instead of running PostgreSQL on the same EC2 instance as the Flask app, RDS gives us:

managed backups
managed patching
encryption
private networking
easier scaling options
better production alignment
2.1 — Create RDS Subnet Group

RDS needs a DB subnet group so AWS knows which subnets it is allowed to place the database in.

Even if the database is Single-AZ, AWS still expects subnets across multiple AZs for resilience and future failover compatibility.

Configuration:

Name: bootcamp-rds-subnets
VPC: bootcamp-vpc
AZs: ap-south-1a, ap-south-1b
Subnets:
  rds-1 → 10.0.5.0/24
  rds-2 → 10.0.6.0/24
Learning

A subnet group is not the database itself. It is a placement boundary for RDS.

This is important because databases should not be placed randomly in public subnets. They belong in isolated private subnets.

2.2 — Create RDS Security Group

The RDS security group controls who can connect to PostgreSQL on port 5432.

Correct design:

bootcamp-rds-sg:
  inbound 5432 from bootcamp-asg-sg

This means only the app instances are allowed to connect to the database.

Bad design:

5432 from 0.0.0.0/0

That would expose the database to the internet.

Learning

Security Groups are stateful firewalls. If inbound traffic is allowed, return traffic is automatically allowed.

The best practice is to reference another security group instead of using public CIDR ranges.

2.3 — Create PostgreSQL RDS

Configuration used:

Engine: PostgreSQL
Version: 15.x
Instance: db.t3.micro / db.t4g.micro
Storage: gp3, 20 GB
Public access: No
Database name: mydb
Port: 5432
Encryption: Enabled
Backups: Disabled for lab cost saving
Performance Insights: Disabled for cost saving
Why public access is disabled

The database should never be directly reachable from the internet. The app tier should be the only layer allowed to talk to it.

Correct flow:

Flask app → RDS

Incorrect flow:

Internet → RDS
Part 3 — Security Groups for the App Tier
Purpose

This part created the network permissions between the ALB, app instances, bastion, and RDS.

Final security groups:

Security Group	Purpose	Inbound Rules
bootcamp-alb-sg	Public ALB	80 and 443 from internet
bootcamp-asg-sg	Private app EC2	8000 from ALB SG, 22 from bastion SG
bootcamp-rds-sg	Private RDS	5432 from ASG SG
Learning

This created layered security:

Internet → ALB only
ALB → EC2 on 8000 only
EC2 → RDS on 5432 only

The internet cannot directly access EC2 or RDS.

This is one of the most important production security principles in the whole project.

Part 4 — Restore Day 2 Backup into RDS
Purpose

RDS was empty after creation. The goal was to restore data from the Day 2 PostgreSQL backup stored in S3.

The data flow was:

S3 backup → Bastion EC2 → RDS PostgreSQL
4.1 — SSH into Bastion and Install PostgreSQL Client

RDS is private, so I could not connect from my laptop directly.

I connected to the bastion:

ssh -i "$HOME\.ssh\bootcamp-keyD3.pem" ec2-user@<BASTION_PUBLIC_IP>

Then installed the PostgreSQL client:

sudo dnf install -y postgresql15
psql --version
Learning

RDS is managed. You do not SSH into RDS. You connect with database clients like psql and pg_restore.

4.2 — Test RDS Connectivity

I exported connection variables:

export DB_HOST=bootcamp4-db.cxkgoacqg6g7.ap-south-1.rds.amazonaws.com
export DB_USER=postgres
export DB_NAME=mydb

Then connected:

psql -h "$DB_HOST" -U "$DB_USER" -d "$DB_NAME"

Inside PostgreSQL:

\dt
\du
\q

At first, \dt showed no tables, which was expected because the backup had not been restored yet.

4.3 — Find and Download Backup from S3

I initially searched the wrong bucket and got:

NoSuchBucket

Then I found the correct object:

s3://nextwork-website-project-jeyson/backups/mydb_20260424_094105.dump

Downloaded it:

aws s3 cp s3://nextwork-website-project-jeyson/backups/mydb_20260424_094105.dump /tmp/mydb_backup.dump
ls -lh /tmp/mydb_backup.dump
Problem encountered

The EC2 role originally did not have enough S3 permissions:

AccessDenied: not authorized to perform s3:ListBucket
Fix

Attached the correct S3 read permissions to the EC2 IAM role.

Learning

Cloud failures are often IAM problems, not infrastructure problems.

4.4 — Restore Backup

Restore command:

pg_restore --no-owner --no-acl -h "$DB_HOST" -U "$DB_USER" -d "$DB_NAME" -v /tmp/mydb_backup.dump

I used:

--no-owner
--no-acl

because the original database roles from Day 2 may not exist in RDS.

Problem encountered

At one point, the command failed because $DB_HOST was empty:

could not translate host name "-U"
Fix

Re-exported the environment variables.

Learning

Environment variables exist only in the current shell session. If they are missing, commands can fail in confusing ways.

4.5 — Verify Restore

Connected again:

psql -h "$DB_HOST" -U "$DB_USER" -d "$DB_NAME"

Verified tables:

\dt
SELECT * FROM users;

Result showed the users table and restored rows.

Learning

A backup is not proven until it is restored and verified.

Part 5 — Launch Template + Auto Scaling Group
Purpose

The goal was to move away from manually configured servers.

Instead of SSHing into EC2 and installing the app manually, every instance should configure itself automatically at boot.

This is the beginning of immutable infrastructure.

5.1 — Create Launch Template

Configuration:

Name: bootcamp-app-lt
AMI: Amazon Linux 2023
Instance type: t3.micro
Key pair: bootcamp-keyD3
Security group: bootcamp-asg-sg
IAM role: bootcamp-ec2-s3-role

Important:

Do not set subnet or public IP in the Launch Template.

The ASG controls networking.

Learning

The Launch Template describes what an instance is.
The ASG decides where and how many instances to run.

5.2 — User Data Script

The user data script bootstraps the app.

Example:

#!/bin/bash
set -e
exec > /var/log/user-data.log 2>&1

dnf install -y git python3-pip

cd /home/ec2-user
rm -rf Dev-Labs
git clone https://github.com/Jeyson1-ux/Dev-Labs.git

cd Dev-Labs/day4

pip3 install -r requirements.txt

export DB_LINK="postgresql://postgres:<PASSWORD>@bootcamp4-db.cxkgoacqg6g7.ap-south-1.rds.amazonaws.com:5432/mydb"

nohup gunicorn -b 0.0.0.0:8000 app:app > /var/log/app.log 2>&1 &
Important log files
/var/log/user-data.log
/var/log/app.log

These were essential for debugging.

Problems Encountered in User Data
Problem 1 — Placeholders not replaced

Error:

your-fork: No such file or directory

Cause:

git clone https://github.com/<your-fork>/<repo>.git

Fix:

git clone https://github.com/Jeyson1-ux/Dev-Labs.git
Problem 2 — Wrong directory path

Error:

cd: Dev-Labs/day2/docs/app: No such file or directory

Fix:

cd Dev-Labs/day2

Later, after restructuring:

cd Dev-Labs/day4
Problem 3 — --break-system-packages unsupported

Error:

no such option: --break-system-packages

Fix:

pip3 install -r requirements.txt
Problem 4 — App did not update after GitHub push

Cause:

Running EC2 instances already had old cloned code.

Fix:

Replace ASG instances or run instance refresh.

Learning

GitHub push is not deployment. Servers only get new code when they pull it.

5.3 — Test Launch Template Manually

Before creating the ASG, I launched one test instance in a private subnet.

Then SSH flow:

Laptop → Bastion → Private EC2

Commands:

sudo tail -100 /var/log/user-data.log
tail -100 /var/log/app.log
curl http://localhost:8000/

Successful output:

HTTP 200 / app HTML returned
Gunicorn listening on 0.0.0.0:8000
Learning

Always test one instance before scaling. Debugging one instance is easier than debugging an ASG replacement loop.

5.4 — Create Auto Scaling Group

Configuration:

Name: bootcamp-asg
Launch Template: bootcamp-app-lt
VPC: bootcamp-vpc
Subnets: private-1, private-2
Desired: 1
Minimum: 1
Maximum: 3
Health check: EC2 initially
Learning

The ASG maintains desired capacity. If an instance dies, ASG launches a replacement.

Part 6 — Application Load Balancer
Purpose

The app instances are private, so users cannot access them directly.

The ALB becomes the public entry point.

Traffic path:

User → ALB → Target Group → EC2 app on port 8000
6.1 — Create Target Group

Final correct Target Group:

Name: bootcamp8000
Target type: Instances
Protocol: HTTP
Port: 8000
VPC: bootcamp-vpc
Health check path: /
Success code: 200

The health check path is / because the Flask app has:

@app.route("/")
Problem encountered

The original target group registered instances on port 80, but the app runs on port 8000.

This caused:

Unhealthy — Request timed out
Fix

Created a new target group on port 8000 and attached it properly to the ASG and ALB listener.

6.2 — Create ALB

Configuration:

Name: bootcamp-alb
Scheme: Internet-facing
VPC: bootcamp-vpc
Subnets: public-1, public-2
Security group: bootcamp-alb-sg
Listener: HTTP 80
Forward to: bootcamp8000
Learning

The ALB must be in public subnets because users access it from the internet.

The EC2 instances remain private.

6.3 — Attach Target Group to ASG

In the ASG integrations tab, attached:

bootcamp8000

Enabled:

Elastic Load Balancing health checks
Learning

EC2 health check only checks if the instance is alive.

ELB health check checks if the application is actually responding correctly.

A hung Gunicorn process would be caught by ELB health checks, not basic EC2 health checks.

6.4 — Fix Security Group Rules

Final correct rule:

bootcamp-asg-sg inbound:
  8000 from bootcamp-alb-sg

Removed wrong rule:

Custom TCP port 0
Learning

The app can be running perfectly, but if the security group blocks ALB traffic, the target will still be unhealthy.

6.5 — Verify ALB

Verified from instance:

curl http://localhost:8000/
curl http://10.0.3.67:8000/

Verified from browser:

http://bootcamp-alb-521288343.ap-south-1.elb.amazonaws.com

Result:

App loaded through ALB
Targets healthy
Part 7 — Route 53 + ACM + HTTPS
Purpose

The goal was to replace the ugly ALB DNS name with a real domain and HTTPS.

Final domain:

https://www.devvie.se
7.1 — Route 53 Hosted Zone

Created a hosted zone for:

devvie.se

Then copied AWS nameservers.

7.2 — Update one.com Nameservers

At one.com, changed DNS authority from one.com to AWS Route 53.

This was required because creating a hosted zone is not enough. The registrar must point the domain to Route 53 nameservers.

Problem encountered

one.com rejected one AWS nameserver.

Fix

Used the accepted AWS nameservers and completed the nameserver change.

Learning

DNS ownership depends on authoritative nameservers, not where records exist.

7.3 — Create A Records

Created Alias A records:

devvie.se → ALB
www.devvie.se → ALB
What is an A record?

An A record maps a domain name to an IP address.

In Route 53, an Alias A record can point to AWS resources like an ALB.

This is better than hardcoding IP addresses because ALB IPs can change.

7.4 — Request ACM Certificate

Requested certificate for:

www.devvie.se

Used DNS validation.

Learning

Certificates must match the exact domain in the browser.

www.devvie.se ≠ devvie.se
7.5 — Create ACM CNAME Validation Record

ACM provided:

_cac9214a4b3fb721b8bed08d629ca233.www.devvie.se

In Route 53, the correct record name was:

_cac9214a4b3fb721b8bed08d629ca233.www

because Route 53 automatically appends .devvie.se.

Verified with:

nslookup -type=CNAME _cac9214a4b3fb721b8bed08d629ca233.www.devvie.se 8.8.8.8

Result showed:

acm-validations.aws

Then ACM changed to:

Issued
7.6 — Add HTTPS Listener

Added ALB listener:

HTTPS 443
Certificate: www.devvie.se
Forward to: bootcamp8000

Added ALB SG inbound:

443 from 0.0.0.0/0
7.7 — Browser Cache Issue

Normal browser showed the old one.com certificate, but incognito worked.

Cause:

Browser / ISP DNS cache

Fix:

ipconfig /flushdns

Also used incognito mode.

Learning

DNS propagation can make a correct AWS setup appear broken.

Part 8 — Scaling Policies
Purpose

Scaling policies allow the ASG to increase or decrease capacity based on demand.

Target tracking policy:

Metric: Average CPU utilization
Target: 50%
Instance warmup: 100 seconds
Learning

CPU scaling is simple, but not always ideal.

Better metrics depend on the app:

API app → Request count per target
Queue app → Queue depth
Latency-sensitive app → Response time
Batch workers → Job backlog

A scheduled scaling policy is better when traffic is predictable, such as Black Friday, payroll processing, or daily morning spikes.

Final Repository Structure

Recommended structure:

day4/
├── exercise.md
├── readme.md
├── user-data.sh
├── app.py
├── config.py
├── requirements.txt
└── templates/
    ├── index.html
    └── users.html
requirements.txt
flask==3.0.3
gunicorn==21.2.0
psycopg2-binary==2.9.9
SQLAlchemy==2.0.36
config.py
import os


class Config:
    DB_LINK = os.getenv("DB_LINK")

    if not DB_LINK:
        raise RuntimeError("DB_LINK is not set")
app.py

The app uses Flask, SQLAlchemy, PostgreSQL, and DB_LINK from the environment.

Important route behavior:

GET /       → homepage
POST /signup → create user
GET /users → list users
Major Gotchas and Fixes
1. Wrong SSH key

Problem:

Permission denied (publickey)

Fix:

Used correct key:

ssh -i "$HOME\.ssh\bootcamp-keyD3.pem" ec2-user@<bastion-ip>
2. S3 bucket typo

Problem:

NoSuchBucket

Fix:

Used exact bucket name and recursive listing.

3. IAM denied S3 access

Problem:

AccessDenied: s3:ListBucket

Fix:

Attached S3 read permissions to EC2 IAM role.

4. Empty environment variables

Problem:

could not translate host name "-U"

Fix:

Re-exported DB variables.

5. Launch Template VPC mismatch

Problem:

Security group and subnet belong to different networks

Fix:

Used subnet and security group from same VPC.

6. Wrong repo path in user_data

Problem:

No such file or directory

Fix:

Updated correct repo path.

7. Target group port mismatch

Problem:

Target unhealthy on port 80

Fix:

Created target group on port 8000.

8. ALB could not reach EC2

Problem:

Request timed out

Fix:

Allowed 8000 from ALB SG to ASG SG.

9. ACM stuck pending

Problem:

Wrong CNAME record.

Fix:

Created correct CNAME ending with .www.

10. HTTPS certificate mismatch

Problem:

ERR_CERT_COMMON_NAME_INVALID

Fix:

Used the exact domain covered by the certificate:

https://www.devvie.se
Final Result

The final application is reachable at:

https://www.devvie.se

with:

HTTPS padlock
Route 53 DNS
ACM TLS certificate
ALB public entry point
Target Group on port 8000
ASG-managed private EC2 instances
PostgreSQL RDS in private subnet
Professional Summary

This project deployed a Flask web application on AWS using a production-style architecture. The application runs on private EC2 instances managed by an Auto Scaling Group, receives traffic through an internet-facing Application Load Balancer, stores data in private PostgreSQL RDS, and is exposed through Route 53 with HTTPS using ACM. The project included real debugging of IAM, SSH, user_data, target groups, security groups, DNS propagation, and certificate validation.

Key DevOps Lessons

Cloud engineering is not just creating resources.

It is understanding how layers interact:

DNS → TLS → ALB → Target Group → ASG → EC2 → App → Database

Most real problems happen between layers.

This lab taught me to debug systematically:

1. Check DNS
2. Check ALB listener
3. Check target group health
4. Check security groups
5. Check app process
6. Check app logs
7. Check database connectivity