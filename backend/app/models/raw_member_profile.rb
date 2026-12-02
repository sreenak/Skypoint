# RAW / LANDING row: exactly what the source sent, all text.
class RawMemberProfile < ApplicationRecord
  belongs_to :load_batch
end
