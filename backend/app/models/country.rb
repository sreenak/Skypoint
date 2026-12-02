class Country < ApplicationRecord
  self.primary_key = "code"

  def members_relation = CountryTable.model_for(code).all
end
