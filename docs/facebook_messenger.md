> [!WARNING]
> DEPRECATED

# Facebook Messenger

> [!NOTE]
> [Care Connect](https://www.messenger.com/t/571071729431174)

> [!NOTE]
> [Care Connect Staging](https://www.messenger.com/t/662974030223561)

## References

[Messenger Plantform Welcome Screen](https://developers.facebook.com/docs/messenger-platform/discovery/welcome-screen)

[Reference Send API](https://developers.facebook.com/docs/messenger-platform/reference/send-api/)

## Webhook Endpoints

### /webhooks/messenger/assistant

- depending on the recipient id (Facebook Page id)
  - if Facebook Page ID is Care Connect Assistant FB Page
    - meant to assist the account on their day to day operation, basically this is `Provider::OperationAgent`
  - if Facebook Page ID is Organization Facebook Page (`Contact::FacebookPage`)
    - Meant to assist the customer for scheduling

Subscription needed are:

- messages
- messaging_postbacks
- message_deliveries
- message_reads
- messaging_referrals
- message_reactions
- response_feedback
