docker run -ti ruby:3.3.7-slim bash

> - for using registry ghcr.io
>   > [!NOTE] need a GitHub PAT with write:packages and read:packages scopes:
>   > at: github.com → Settings → Developer settings → Personal access tokens
>   > https://github.com/settings/tokens
>   >
>   > Use a GITHUB_TOKEN if private repositories are needed for the image
>   > GHCR_TOKEN=$(gh config get -h github.com oauth_token)

# On the Hetzner server
mkdir -p /usr/share/libpostal
docker run --rm \
  -v /usr/share/libpostal:/usr/share/libpostal \
  ghcr.io/qen/careconnect/app \
  libpostal_data download all /usr/share/libpostal

docker buildx build --platform linux/amd64 -t careapp .

> colima start --profile amd64 --arch x86_64 --vm-type qemu
colima start --profile amd64 --arch x86_64 --vm-type vz --vz-rosetta --memory 8 --edit

docker context use colima-amd64

docker buildx build -t careapp .

  ssh deploy@careconnect-sg-cpx32-1
  sudo fallocate -l 8G /swapfile
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile
  sudo swapon /swapfile
  echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab

docker context use colima-amd64
docker build -t careconnect/libpostal -f Dockerfile.libpostal .

ssh -L 127.0.0.1:5000:localhost:5000 -N deploy@careconnect-sg-cpx32-1
docker tag careconnect/libpostal host.lima.internal:5000/careconnect/libpostal
docker push host.lima.internal:5000/careconnect/libpostal

docker buildx build --output=type=registry --platform linux/amd64 --builder kamal-local-docker-container -t host.lima.internal:5000/qen/careconnect/app:deployment-documentation -t host.lima .internal:5000/qen/careconnect/app:latest --label service="careconnect" --secret id="RAILS_MASTER_KEY" --file Dockerfile .

colima stop --profile amd64
colima start --profile amd64 --arch x86_64 --vm-type vz --vz-rosetta --memory 8 --edit
