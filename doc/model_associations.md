# Model Associations

## Notation

```
A ----< B      A has_many B  (one-to-many)
A >---- B      A belongs_to B
A ----o B      A has_many B (optional / polymorphic target)
[poly]         polymorphic association
(STI)          single-table inheritance
* = tenant     model lives in per-organization schema
```

---

## Public Schema (shared across all tenants)

```
+----------------+        +-----------------+        +------------------+
|    Account     |        |   Affiliation   |        |   Organization   |
|  (Devise login)|---<    | (org_affiliat.) |    >---|   (= tenant)     |
|                |  1     |                 |  *     |                  |
|  email         |        | roles: flag     |        | tenant_name      |
|  first_name    |        |   [:owner,      |        | plan: enum       |
|  last_name     |        |    :admin,      |        | status: enum     |
|  locale        |        |    :user]       |        | locale, timezone |
+-------+--------+        +-----------------+        +--------+---------+
        |                                                     |
        | has_many :identities (as: :user)                   | has_many :contacts
        |                                                     |   (as: :owner)
+-------v--------+                                   +-------v-----------+
|   Identity     |                                   | Contact::Record   |
|  (OAuth SSO)   |                                   |  (STI, polymorphic|
|                |                                   |   to many owners) |
| user: [poly]   |                                   |                   |
| medium: enum   |                                   | owner: [poly]     |
|   messenger    |                                   | type (STI)        |
|   instagram    |                                   | identity (value)  |
|   gmail        |                                   | primary: bool     |
|   apple        |                                   +-------------------+
+----------------+
                                              Contact::Record subtypes (STI):
+----------------+                            +----------------------------+
|     Admin      |                            | Contact::Address           |
| (Devise login) |---< has_many :identities   | Contact::Email             |
|                |       (as: :user)          | Contact::Number            |
| email          |                            | Contact::Messenger  (*)    |
+----------------+                            | Contact::FacebookPage      |
                                              | Contact::Instagram         |
                                              +----------------------------+

   (*) Contact::Messenger has_many :conversations (as: :channel)
```

---

## Patient Access (Public Schema)

```
+--------------------+       +---------------------+
|  Patient::Account  |       | Patient::Permission |
|  (Devise login)    |       |                     |
|                    |       | status: enum        |
|  first_name        |---<   |   authored          |
|  last_name         |  1    |   pending           |
|  email             |       |   granted           |
+--------------------+       |   revoked           |
         |                   |                     |
         | has_many :records  | account >-----------+
         |                   | provider >--- Practitioner::Organization
+--------v-----------+       +---------------------+
| Patient::Record  * |
| (tenant copy)      |
|                    |
| code (prefix "C")  |
| full_name          |
| email, msisdn      |
| full_address       |
| age, birth_date    |
| embedding: vector  |
+--------+-----------+
         |
         |---< has_many :journals
         |       (Patient::Journal *)
         |
         +---< has_many :clinical_tests
                 (Patient::ClinicalTest *)
```

---

## Tenant Schema — Provider & Scheduling

Includes `Provider::Profile`, `Calendar::*` models. Switch with `organization.switch { ... }`.

```
+--------------------+
|  Provider::Profile |  *
|                    |
|  code (prefix "P") |
|  full_name         |
|  birth_date        |
|  embedding: vector |
+----+------+--------+
     |      |
     |      | via WorkingHourSchedule concern:
     |      |
     |      +---< has_many :schedules (as: :owner)
     |      |      +----------------------+
     |      |      | Calendar::Schedule * |
     |      |      |                      |
     |      |      | rrule (iCal string)  |
     |      |      | status: enum         |
     |      |      |   upcoming/active/   |
     |      |      |   cancelled/occured  |
     |      |      | occurrence: enum     |
     |      |      |   recurring / once   |
     |      |      | owner: [poly]        |
     |      |      +----------------------+
     |      |
     |      +---< has_many :working_hours (as: :owner)
     |      |      +------------------------+
     |      |      | Calendar::WorkingHour *|
     |      |      |                        |
     |      |      | wday (0=Sun..6=Sat)    |
     |      |      | opening hour           |
     |      |      | closing hour           |
     |      |      | slots (capacity/hour)  |
     |      |      | timezone               |
     |      |      | owner: [poly]          |
     |      |      +----------+-------------+
     |      |                 |
     |      |                 +---< has_many :events
     |      |
     |      +---< has_many :events (as: :owner)
     |             |
     +-------------v--------------------------+
     |          Calendar::Event  *            |
     |                                        |
     |  owner:    [poly] -> Provider::Profile |
     |  customer: [poly] -> Customer::Record  |
     |                   or Patient::Record   |
     |  working_hour: -> Calendar::WorkingHour|
     |                                        |
     |  starts_at, ends_at, duration          |
     |  title, description                    |
     |  list_date, position (acts_as_list)    |
     |  status: enum                          |
     |    upcoming / in_session /             |
     |    occured / cancelled / tentative     |
     |  embedding: vector                     |
     +----------------------------------------+
              |
              +---< (has_many :attendees — planned)
                     +------------------------+
                     | Calendar::Attendee   * |
                     |                        |
                     | event >-------+        |
                     | participant:  |        |
                     |   [poly]      |        |
                     +------------------------+
```

### Customer::Record (Tenant)

```
+----------------------+
|  Customer::Record  * |
|                      |
|  code (prefix "C")   |
|  full_name           |
|  email, msisdn       |
|  full_address        |
|  age, birth_date     |
|  embedding: vector   |
+----------+-----------+
           |
           +---< has_many :booked_events
                   class: Calendar::Event (as: :customer)
```

---

## Conversation & Messaging

```
+---------------------+        +----------------------+
| Contact::Messenger  |        | Contact::FacebookPage|
| (STI subtype of     |        | (STI subtype of      |
|  Contact::Record)   |        |  Contact::Record)    |
|                     |        |                      |
| identity = sender_id|        | identity = page_id   |
| owner: [poly]       |        | page_access_token    |
|   -> Account        |        +----------+-----------+
|   -> Organization   |                   |
+----------+----------+                   |
           |                              |
           | has_many :conversations      | used as :recipient
           |   (as: :channel)             |   in Conversation::Record
           |                              |
           +--------v---------------------+
                    |
        +-----------v------------------+
        | Conversation::Record  *      |
        |                              |
        | owner:     [poly]            |
        |   -> Contact::Messenger      |  (anonymous, no account yet)
        |   -> Account                 |  (once linked)
        | channel:   [poly, optional]  |
        |   -> Contact::Messenger      |
        | recipient: [poly, optional]  |
        |   -> Contact::FacebookPage   |
        |   -> MessengerAssistant::FB..|  (default fallback)
        |                              |
        | status: enum                 |
        |   active / archived / failure|
        | state (agent type)           |
        | last_message_at              |
        |                              |
        | Redis sorted sets:           |
        |   queued_messages (5d TTL)   |
        |   llm_messages    (5d TTL)   |
        |   failed_messages (3d TTL)   |
        +-----------+------------------+
                    |
                    +---< has_many :threads
                           +-------------------------+
                           | Conversation::Thread  * |
                           |                         |
                           | record >---------+      |
                           | role: enum       |      |
                           |   system/user/   |      |
                           |   assistant/tool |      |
                           | status: enum     |      |
                           | body (text)      |      |
                           | llm_message      |      |
                           |   (YAML dump)    |      |
                           | received_at      |      |
                           | author: optional |      |
                           |   Contact::Mess..|      |
                           | recipient: opt.  |      |
                           |   Contact::FBPage|      |
                           +-------------------------+
```

---

## Practitioner Models

```
+--------------------+      +----------------------+
| Practitioner::     |      | Practitioner::       |
|   Account          |      |   Organization       |
| (Devise login)     |      |                      |
|                    |      | has_many :associates |
| has_many :records  |      |   (Practitioner::    |
| has_many           |      |    Record)           |
|  :conversations    |      | has_many :contacts   |
|  (as: :owner)      |      |   (HasManyContacts)  |
+--------+-----------+      +----------+-----------+
         |                             |
         |                             |
+--------v----------------------------v+
| Practitioner::Record   *             |
|                                      |
| belongs_to :account                  |
|   (Account or Practitioner::Account) |
| belongs_to :organization             |
|   (Practitioner::Organization)       |
|                                      |
| role: enum [:owner]                  |
| first_name, last_name                |
| has_many :contacts (HasManyContacts) |
| delegate :schedules -> :account      |
+--------------------------------------+
```

---

## Summary: Polymorphic Owners

Many models use polymorphic `owner` associations. Here is a quick reference:

| Model                  | `owner` can be                                      |
|------------------------|-----------------------------------------------------|
| `Contact::Record`      | `Account`, `Organization`, `Provider::Profile`, `Practitioner::Organization` |
| `Calendar::Event`      | `Provider::Profile`                                 |
| `Calendar::Schedule`   | `Provider::Profile`, `Organization`                 |
| `Calendar::WorkingHour`| `Provider::Profile`, `Organization`                 |
| `Conversation::Record` | `Contact::Messenger` (anon), `Account`              |
| `Identity`             | `Account`, `Admin`                                  |

`Calendar::Event.customer` (polymorphic) can be `Customer::Record` or `Patient::Record`.
