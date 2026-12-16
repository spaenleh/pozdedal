defmodule Pozdedal.Play.Match do
  @moduledoc """
  An online game, from lobby to end. The cards are copied from a card set
  when the match is opened; together with `seed` and the seats they rebuild
  the starting position, and the move log replays the game from there.
  """

  use Ash.Resource,
    otp_app: :pozdedal,
    domain: Pozdedal.Play,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "matches"
    repo Pozdedal.Repo
  end

  actions do
    defaults [:read]

    create :open do
      description "Opens a lobby hosted by `host_id`, with the host in the first seat."
      accept [:host_id]
      argument :card_set_id, :uuid, allow_nil?: false
      change Pozdedal.Play.Changes.OpenMatch
    end

    read :active_for_player do
      description "Unfinished matches the player sits in, most recent first."
      argument :player_id, :uuid, allow_nil?: false
      filter expr(status != :finished and exists(seats, player_id == ^arg(:player_id)))
      prepare build(sort: [updated_at: :desc], load: [seats: :player])
    end

    update :start do
      accept []
      require_atomic? false
      change Pozdedal.Play.Changes.StartMatch
    end

    update :configure do
      description "Changes the variant settings (see `Pozdedal.Settings`) while in the lobby."
      accept [:settings]
      require_atomic? false
      validate attribute_equals(:status, :lobby), message: "the game has already started"
    end

    update :finish do
      accept []
      change set_attribute(:status, :finished)
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :code, :string, allow_nil?: false, public?: true

    attribute :status, :atom,
      allow_nil?: false,
      default: :lobby,
      public?: true,
      constraints: [one_of: [:lobby, :playing, :finished]]

    attribute :seed, :integer, allow_nil?: false, public?: true
    attribute :card_set_name, :string, allow_nil?: false, public?: true
    attribute :cards, {:array, :map}, allow_nil?: false, public?: true

    attribute :settings, :map,
      allow_nil?: false,
      default: %{},
      public?: true,
      description: "Variant settings, see `Pozdedal.Settings`."

    timestamps()
  end

  relationships do
    belongs_to :host, Pozdedal.Play.Player, allow_nil?: false, public?: true
    has_many :seats, Pozdedal.Play.Seat, sort: [position: :asc], public?: true
    has_many :moves, Pozdedal.Play.Move, sort: [index: :asc], public?: true
  end

  identities do
    identity :unique_code, [:code]
  end
end
