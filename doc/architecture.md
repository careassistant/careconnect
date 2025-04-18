[!IMPORTANT]

    Account ( main user login, public model )
      -> identities (Identity also public model)
      has_many :affiliations

    Organization ( tenant )
      has_many :affiliations

    Customer/Record # uuid

    Provider/Profile

[!WARNING]

Regarding the idea of `Patient::Record` that is going to be shared
across tenant, this needs to be `uuid` but this should not have the `activities`
and `audited` capabilities, the only work around is to use `Customer::Record`
to track audit changes using the `subject` polymorphic association

for `audits` possible workaround is to use [associated audits](https://github.com/collectiveidea/audited?tab=readme-ov-file#associated-audits)

[!NOTE]

Invoice/Statement
  - issuer # organization
  - recipient # customer/record

Invoice/Detail

Invoice/Session # calendar/event
