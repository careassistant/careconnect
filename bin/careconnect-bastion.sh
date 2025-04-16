#!/usr/bin/env sh
set -e

bastion='ssh-bastion-AutoScalingGroup-vYObJCaz2kkx'
if [ "$1" = "up" ]; then
  export AWS_PROFILE=careconnect
  aws autoscaling update-auto-scaling-group --auto-scaling-group-name $bastion --min-size 1 --desired-capacity 1
  echo 'waiting for bastion to be available, waiting for 90s'
  sleep 90
  aws autoscaling describe-auto-scaling-groups --auto-scaling-group-name $bastion
fi

if [ "$1" = "down" ]; then
  export AWS_PROFILE=careconnect
  ssh-keygen -R 35.82.246.65 || echo 'remove'
  aws autoscaling update-auto-scaling-group --auto-scaling-group-name $bastion --min-size 0 --desired-capacity 0
  aws autoscaling describe-auto-scaling-groups --auto-scaling-group-name $bastion
fi
