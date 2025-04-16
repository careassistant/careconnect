# TODO in order of priority

- [x] conversation persistence
  - [x] store threads in redis
  - [x] once conversation is archive, persists all redis messages in db
- [x] full unit test, green
- [x] apartment gem, tenancy
- [x] Good Job
- [x] Admin user page
  - [x] good job dashboard
- [x] facebook integration
  - [x] Demo Account for Get Started
  - [x] Quick Replies
  - [x] Chat Persistent Menu Agent Switching
- [x] AI Bot Sign Up
  - [x] Signup Account, Organization and Provider
  - [x] Agent Provider's Administration Agent
- [x] CareConnect Translation
- [x] kamal deployment
  - [x] Dockerfile
  - [x] VPC with bastion
  - [x] aws script to turn off/on bastion
  - [x] ssh jump from bastion
  - [x] Sentry
  - [x] use rails credentials
  - [x] kamal setup
  - [x] kamal accessories redis
  - [x] docker logs to cloudwatch
  - [x] loadbalancer / target group working
  - [ ] dns to load balancer
  - [ ] link facebook app webhook to aws load balancer
- [ ] Account Sign Up linked to an existing organization
- [ ] github private repository
- [ ] deployment image tag semantic versioning see `bin/build_and_deploy.sh`
- [ ] Conversation cron job to archive expired conversation
- [ ] Devise web ui signup
- [ ] AWS SES integration
- [ ] Scheduler checkin
- [ ] rubocop fixes
- [ ] install vLLM
  - [ ] setup vLLM using gemma3

## Research vLLM vs ollama

https://aws.amazon.com/blogs/machine-learning/serving-llms-using-vllm-and-amazon-ec2-instances-with-aws-ai-chips/

### test build dockerfile vllm

https://docs.vllm.ai/en/stable/deployment/docker.html
