#!/bin/bash
set -e
exec > /var/log/user-data.log 2>&1

dnf install -y git python3-pip

cd /home/ec2-user

git clone https://github.com/Jeyson1-ux/Dev-Labs.git
cd Dev-Labs/day2

pip3 install -r requirements.txt

export DB_LINK="postgresql://postgres:Nkoungabible1%21@bootcamp4-db.cxkgoacqg6g7.ap-south-1.rds.amazonaws.com:5432/mydb"

nohup gunicorn -b 0.0.0.0:8000 app:app > /var/log/app.log 2>&1 &