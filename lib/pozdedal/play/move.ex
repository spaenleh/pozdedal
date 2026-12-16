defmodule Pozdedal.Play.Move do
  @moduledoc """
  One entry of a match's move log: the `index`-th move, by `player`, stored
  as JSON (see `encode/1`).
  """

  use Ash.Resource,
    otp_app: :pozdedal,
    domain: Pozdedal.Play,
    data_layer: AshPostgres.DataLayer

  postgres do
    table "moves"
    repo Pozdedal.Repo

    references do
      reference :match, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :record do
      accept [:match_id, :player_id, :index, :data]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :index, :integer, allow_nil?: false, public?: true
    attribute :data, :map, allow_nil?: false, public?: true
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :match, Pozdedal.Play.Match, allow_nil?: false, public?: true
    belongs_to :player, Pozdedal.Play.Player, allow_nil?: false, public?: true
  end

  identities do
    identity :unique_index, [:match_id, :index]
  end

  @doc "A `t:Pozdedal.Engine.Game.move/0` as a JSON-friendly map."
  @spec encode(Pozdedal.Engine.Game.move()) :: map()
  def encode({:lay, card, {col, row}, rotation}),
    do: %{"kind" => "lay", "card" => card, "col" => col, "row" => row, "rotation" => rotation}

  def encode({:harvest, targets}),
    do: %{"kind" => "harvest", "targets" => Enum.map(targets, &Tuple.to_list/1)}

  def encode(:end_turn), do: %{"kind" => "end_turn"}
  def encode(:pass), do: %{"kind" => "pass"}
  def encode(:take_back), do: %{"kind" => "take_back"}

  @doc "The inverse of `encode/1` (keys may be strings or atoms)."
  @spec decode(map()) :: Pozdedal.Engine.Game.move()
  def decode(data) do
    data = Map.new(data, fn {k, v} -> {to_string(k), v} end)

    case data["kind"] do
      "lay" -> {:lay, data["card"], {data["col"], data["row"]}, data["rotation"]}
      "harvest" -> {:harvest, Enum.map(data["targets"], fn [c, r] -> {c, r} end)}
      "end_turn" -> :end_turn
      "pass" -> :pass
      "take_back" -> :take_back
    end
  end
end
