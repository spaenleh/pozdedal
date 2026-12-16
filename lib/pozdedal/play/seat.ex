defmodule Pozdedal.Play.Seat do
  @moduledoc "A player sitting at a match. Seat order is turn order."

  use Ash.Resource,
    otp_app: :pozdedal,
    domain: Pozdedal.Play,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "seats"
    repo Pozdedal.Repo

    references do
      reference :match, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :host do
      description "The host's seat, taken when the match is opened."
      accept [:match_id, :player_id]
      change set_attribute(:position, 0)
    end

    create :join do
      accept [:match_id, :player_id]
      change Pozdedal.Play.Changes.TakeSeat
    end

    destroy :leave do
      require_atomic? false
      change Pozdedal.Play.Changes.LeaveSeat
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :position, :integer, allow_nil?: false, public?: true
    timestamps()
  end

  relationships do
    belongs_to :match, Pozdedal.Play.Match, allow_nil?: false, public?: true
    belongs_to :player, Pozdedal.Play.Player, allow_nil?: false, public?: true
  end

  identities do
    identity :unique_player, [:match_id, :player_id]
    identity :unique_position, [:match_id, :position]
  end
end
