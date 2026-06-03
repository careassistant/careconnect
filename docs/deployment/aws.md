> [!WARNING]
> DEPRECATED

# AWS Cloudformation

https://templates.cloudonaut.io/en/

## 2 Zone VPC
https://templates.cloudonaut.io/en/stable/vpc/#vpc-with-private-and-public-subnets-in-two-availability-zones

- A zone - where app server would be hosted
- B zone - where backend end services like db/redis/elasticsearch should exists

## NAT Gateway

https://templates.cloudonaut.io/en/stable/vpc/#nat-gateway

- on A zone ( where app server would be hosted )

## Bastion

https://templates.cloudonaut.io/en/stable/vpc/#ssh-bastion-hostinstance

- on A zone

### Up/Down Bastion

```sh
bin/careconnect-bastion.sh up
```

```sh
bin/careconnect-bastion.sh down
```

```sh
ssh careconnect-bastion
ssh ec2-user@10.0.19.45
```

```sh
ssh -J careconnect-bastion ec2-user@10.0.19.45 -i ~/.ssh/app.pem
```

or

```sh
ssh careconnect-app
```
> where `careconnect-app` configured with `ProxyJump careconnect-bastion`

## EC2 care-apr25

https://templates.cloudonaut.io/en/stable/ec2/#amazon-linux-2-mutable-private

> [!IMPORTANT]
> Parameters
> Name: careapp-apr25 (suffix month-year)
>
> ParentVPCStack: vpc
>
> ParentSSHBastionStack: ssh-bastion
>
> SubnetName: A Private
>
> KeyName: app
>
> IAMUserSSHAccess: true
>
> AmazonLinux2Version: 20241014.0
>
> RestoreImageId: ami-0bcaacde1147f42f7
>
> InstanceType: c8g.large
>
> IAMUserSSHAccess: true
>
> RootVolumeSize: 124 (GiB)
>
> Log / Backup Rentention: 5

### Init App Server

```sh
sudo yum update -y
sudo yum install docker -y
sudo service docker start
sudo usermod -a -G docker ec2-user
docker run -d --name redis -p 6379:6379 --restart unless-stopped redis
```
