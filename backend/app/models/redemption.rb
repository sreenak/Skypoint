# Flattened redemption transaction (one row per txn_id, latest feed wins).
class Redemption < ApplicationRecord
  self.primary_key = "txn_id"

  belongs_to :load_batch
end
