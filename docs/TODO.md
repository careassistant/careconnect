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
  - [x] dns to load balancer
  - [x] link facebook app webhook to aws load balancer
- [x] github private repository
- [x] deployment image tag semantic versioning see `bin/deploy.sh`
- [x] Account Sign Up linked to an existing organization
- [x] Public activities gem
- [x] Audited gem
- [x] Conversation State changed needs to clear and commit llm_messages
- [x] [Good Job health check probes](https://github.com/bensheldon/good_job?tab=readme-ov-file#cli-http-health-check-probes)
- [x] Conversation cron job to archive expired conversation
  - [x] conversation `llm_message_histories` needs to filter `at` `1.hour.ago`
- [x] Organization searchable
- [x] Basic Home WIP
  - [x] Privacy Policy
- [!] Messenger invite using [ref parameter](https://developers.facebook.com/docs/messenger-platform/discovery/m-me-links)
- [!] Devise web ui signup
  - [ ] email layout
  - [ ] use aws ses for sending email
- [ ] Authorization Policies
- [x] Account with multiple tenant update latest `current_tenant_name` on switch
- [ ] Scheduler checkin
- [ ] receiving email AWS SES integration
- [ ] rubocop fixes
- [!] install vLLM
  - [ ] setup vLLM using gemma3
- [ ] Active Storage secure uploaded files, presigned url in cdn
  - NOTE: current bucket policy only allows `/assets/*` get object access, for security

- [x] postgresql `pg_search`
  - [-] `timescaledb`
- [-] redpanda for message stream processing,
  - [-] store aggregated analytics in timescaledb

# ViteJS / Action Cable

- [x] app spa [tailwindcss template](https://github.com/daemon-bixia/Avian-Template)
  - [ ] customer CRUD interface
  - [ ] staff (providers/profiles) CRUD interface
  - [ ] catalogs CRUD interface
    - [ ] models
    - [ ] migrations

- [x] [Commerce module](https://claude.ai/share/aadb6109-e6c4-46c2-ba28-511196d94a81)
  - [x] orders
    - [x] belongs to staff
  - [x] invoices
    - [x] invoice item is order id

## [!] Research vLLM vs ollama

https://aws.amazon.com/blogs/machine-learning/serving-llms-using-vllm-and-amazon-ec2-instances-with-aws-ai-chips/

### test build dockerfile vllm

https://docs.vllm.ai/en/stable/deployment/docker.html
