# limactl

```sh
limactl create --name=aarch64
```
> make sure you have 8gb of ram

ensure that you are using `aarch64`

### set LIMA_INSTANCE=aarch64

```sh
export LIMA_INSTANCE=aarch64
```

```sh
nerdctl.lima ls
```

```sh
nerdctl.lima build -t care_connect-base -f Dockerfile.base .
nerdctl.lima build -t care_connect-libpostal -f Dockerfile.libpostal .
nerdctl.lima build -t care_connect-libtorch -f Dockerfile.libtorch .
nerdctl.lima build -t care_connect .
```

#### manually build care_connect-cached-model

> considering that on Dockerfile
> `COPY --from=care_connect-cached-model /careconnect/models /careconnect/models`
> is commented out

```sh
nerdctl.lima run -ti care_connect bash
$ export XDG_CACHE_HOME=/careconnect/models
$ ORT_DISABLE_CPUINFO=1 APARTMENT_DISABLE_INIT=true SECRET_KEY_BASE_DUMMY=1 ./bin/rails informers:dowload_model
$ exit
```

```sh
nerdctl.lima commit <container_id> care_connect-cached-model
```

### Upload to ECR

```sh
export AWS_PROFILE=careconnect
export ECR_URI=342459433666.dkr.ecr.us-west-2.amazonaws.com
aws ecr get-login-password --region us-west-2 | nerdctl.lima login --username AWS --password-stdin ${ECR_URI}
nerdctl.lima tag care_connect-base ${ECR_URI}/careconnect/base
nerdctl.lima tag care_connect-libpostal ${ECR_URI}/careconnect/libpostal
nerdctl.lima tag care_connect-libtorch ${ECR_URI}/careconnect/libtorch
nerdctl.lima tag care_connect-cached-model ${ECR_URI}/careconnect/cached-model
nerdctl.lima tag care_connect ${ECR_URI}/careconnect/app
nerdctl.lima push ${ECR_URI}/careconnect/base
nerdctl.lima push ${ECR_URI}/careconnect/libpostal
nerdctl.lima push ${ECR_URI}/careconnect/libtorch
nerdctl.lima push ${ECR_URI}/careconnect/cached-model
nerdctl.lima push ${ECR_URI}/careconnect/app
```
