# TODO in order of priority

- [x] conversation persistence
  - [x] store threads in redis
  - [x] once conversation is archive, persists all redis messages in db
- [x] full unit test, green
- [x] apartment gem, tenancy
- [x] Good Job
- [x] Admin user page
  - [x] good job dashboard
- [ ] facebook integration
- [ ] AI Bot Sign Up
- [ ] Devise web ui signup / email confirmation
- [ ] AWS SES integration
- [ ] Scheduler checkin
- [ ] rubocop fixes
- [ ] install vLLM
- [ ] kamal deployment
  - setup vLLM using gemma3

## Research vLLM vs ollama

https://aws.amazon.com/blogs/machine-learning/serving-llms-using-vllm-and-amazon-ec2-instances-with-aws-ai-chips/

### test build dockerfile vllm

https://docs.vllm.ai/en/stable/deployment/docker.html
