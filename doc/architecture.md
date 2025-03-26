Account ( main user login, public model )
  -> identities
  has_many :affiliations

Organization ( tenant )
  has_many :affiliations

Customer/Record # uuid

Provider/Profile

Invoice/Statement
Invoice/Entry
