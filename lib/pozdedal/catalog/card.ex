defmodule Pozdedal.Catalog.Card do
  @moduledoc """
  One card design. `rows` uses the format of `Pozdedal.Engine.Card.from_rows/3`:
  `#` wall, `.` path, digit `n` = the n-th entry of `treasures`.
  """

  use Ash.Resource,
    otp_app: :pozdedal,
    domain: Pozdedal.Catalog,
    data_layer: AshPostgres.DataLayer

  alias Pozdedal.Engine

  postgres do
    table "cards"
    repo Pozdedal.Repo

    references do
      reference :card_set, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      primary? true
      accept [:code, :position, :rows, :treasures]
    end

    update :update do
      primary? true
      accept [:rows, :treasures]
      require_atomic? false
    end
  end

  validations do
    validate Pozdedal.Catalog.Validations.PlayableCard
  end

  attributes do
    uuid_primary_key :id
    attribute :code, :string, allow_nil?: false, public?: true
    attribute :position, :integer, allow_nil?: false, public?: true, default: 0
    attribute :rows, {:array, :string}, allow_nil?: false, public?: true

    attribute :treasures, {:array, :atom},
      allow_nil?: false,
      public?: true,
      constraints: [items: [one_of: Engine.Treasures.kinds()]]

    timestamps()
  end

  relationships do
    belongs_to :card_set, Pozdedal.Catalog.CardSet, allow_nil?: false
  end

  identities do
    identity :unique_code_in_set, [:card_set_id, :code]
  end

  @doc "The engine card for this design (raises on an invalid design)."
  @spec to_engine!(t()) :: Engine.Card.t()
  def to_engine!(card) do
    {:ok, engine_card} = Engine.Card.from_rows(card.code, card.rows, card.treasures)
    engine_card
  end
end
