# Cheat Sheet

```ruby
let!(:account) { create(:account) }
let!(:org) { account.organizations.first }
let!(:pros) { create_list(:provider_profile, 2) }
let(:pro) { pros.first }
let!(:customer) { create(:customer_record) }
let!(:conversation) { create(:conversation_record, owner: account, channel: messenger_contact) }
let!(:messenger_contact) { create(:contact_messenger, owner: account) }

before do
  conversation.queued_messages.clear
  conversation.llm_messages.clear
end

let!(:graph_facebook_com) do
  stub_request(:post, "https://graph.facebook.com/v22.0/#{ENV.fetch("MESSENGER_ASSISTANT_PAGE_ID")}/messages?access_token=MESSENGER_ASSISTANT_TOKEN")
    .to_return(status: 200, body: "{}", headers: {"Content-Type" => "application/json;charset=utf-8"})
end
```
