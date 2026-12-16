defmodule Pozdedal.Catalog.CardSet do
  @moduledoc "A named deck of card designs, all of the same grid size."

  use Ash.Resource,
    otp_app: :pozdedal,
    domain: Pozdedal.Catalog,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "card_sets"
    repo Pozdedal.Repo
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      primary? true
      accept [:name, :size]
      argument :cards, {:array, :map}, default: []
      change manage_relationship(:cards, type: :create)
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, allow_nil?: false, public?: true
    attribute :size, :integer, allow_nil?: false, public?: true, constraints: [min: 3, max: 9]
    timestamps()
  end

  relationships do
    has_many :cards, Pozdedal.Catalog.Card, sort: [position: :asc], public?: true
  end

  identities do
    identity :unique_name, [:name]
  end
end
