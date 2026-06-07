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

> [!TIP]
> Edit memory set to `8`

```sh
export AWS_PROFILE=careconnect
export ECR_URI=342459433666.dkr.ecr.us-west-2.amazonaws.com
aws ecr get-login-password --region us-west-2 | docker login --username AWS --password-stdin ${ECR_URI}
```

```sh
export ECR_URI=342459433666.dkr.ecr.us-west-2.amazonaws.com
docker build -t ${ECR_URI}/careconnect/base -f Dockerfile.base .
docker build -t ${ECR_URI}/careconnect/libpostal -f Dockerfile.libpostal .
docker build -t ${ECR_URI}/careconnect/libtorch -f Dockerfile.libtorch .
docker build -t ${ECR_URI}/careconnect/app .
```

#### manually build care_connect-cached-model

> [!NOTE]
> considering that on Dockerfile
> `COPY --from=care_connect-cached-model /careconnect/models /careconnect/models`
> is commented out

```sh
docker run -ti care_connect bash
$ export XDG_CACHE_HOME=/careconnect/models
$ ORT_DISABLE_CPUINFO=1 APARTMENT_DISABLE_INIT=true SECRET_KEY_BASE_DUMMY=1 ./bin/rails informers:dowload_model
$ exit
```

```sh
docker commit <container_id> ${ECR_URI}/careconnect/cached-model
```

### Upload to ECR

```sh
export AWS_PROFILE=careconnect
export ECR_URI=342459433666.dkr.ecr.us-west-2.amazonaws.com
aws ecr get-login-password --region us-west-2 | docker login --username AWS --password-stdin ${ECR_URI}
docker tag care_connect-base ${ECR_URI}/careconnect/base
docker tag care_connect-libpostal ${ECR_URI}/careconnect/libpostal
docker tag care_connect-libtorch ${ECR_URI}/careconnect/libtorch
docker tag care_connect-cached-model ${ECR_URI}/careconnect/cached-model
docker tag care_connect ${ECR_URI}/careconnect/app
docker push ${ECR_URI}/careconnect/base
docker push ${ECR_URI}/careconnect/libpostal
docker push ${ECR_URI}/careconnect/libtorch
docker push ${ECR_URI}/careconnect/cached-model
docker push ${ECR_URI}/careconnect/app
```

# cfn-hup Service disabled temporarily

```sh
systemctl list-units --type=service

sudo systemctl stop cfn-hup.service
sudo systemctl disable cfn-hup.service

sudo systemctl stop acpid.service
sudo systemctl stop atd.service
sudo systemctl disable acpid.service
sudo systemctl disable atd.service

sudo systemctl stop amazon-ssm-agent.service
sudo systemctl stop amazon-cloudwatch-agent.service
sudo systemctl disable amazon-ssm-agent.service
sudo systemctl disable amazon-cloudwatch-agent.service

sudo systemctl stop getty@tty1.service
sudo systemctl stop serial-getty@ttyS0.service
sudo systemctl disable getty@tty1.service
sudo systemctl disable serial-getty@ttyS0.service

```
