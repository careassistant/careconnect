[!IMPORTANT]

    Account ( main user login, public model )
      -> identities (Identity also public model)
      has_many :affiliations

    Organization ( tenant )
      has_many :affiliations

    Customer/Record # uuid

    Provider/Profile

[!NOTE]

Invoice/Statement
  - issuer # organization
  - customer # customer/record

Invoice/Detail

[!TIP]
Invoice/SessionRef # calendar/event
