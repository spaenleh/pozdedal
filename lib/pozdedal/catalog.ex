defmodule Pozdedal.Catalog do
  @moduledoc """
  Card sets and their card designs. A game snapshots the cards of a set when
  it starts, so editing a set never changes games already running.
  """

  use Ash.Domain, otp_app: :pozdedal

  alias Pozdedal.Catalog.{Card, CardSet}
  alias Pozdedal.Engine.CardSetFile

  resources do
    resource CardSet do
      define :list_card_sets, action: :read
      define :get_card_set, action: :read, get_by: [:id]
      define :get_card_set_by_name, action: :read, get_by: [:name]
      define :create_card_set, action: :create
    end

    resource Card do
      define :get_card, action: :read, get_by: [:id]
      define :update_card, action: :update
    end
  end

  @doc "Imports a card set JSON file (see `Pozdedal.Engine.CardSetFile`)."
  @spec import_file(String.t()) :: {:ok, CardSet.t()} | {:error, term()}
  def import_file(path) do
    with {:ok, json} <- File.read(path),
         {:ok, %{"name" => name, "size" => size, "cards" => cards}} <- Jason.decode(json),
         {:ok, _} <- CardSetFile.decode(Jason.decode!(json)) do
      cards =
        cards
        |> Enum.with_index()
        |> Enum.map(fn {c, i} ->
          %{code: c["id"], position: i, rows: c["rows"], treasures: c["treasures"]}
        end)

      create_card_set(%{name: name, size: size, cards: cards})
    end
  end

  @doc "The set's cards as engine cards, in set order."
  @spec engine_cards(CardSet.t()) :: [Pozdedal.Engine.Card.t()]
  def engine_cards(%CardSet{} = set) do
    set
    |> Ash.load!(:cards)
    |> Map.fetch!(:cards)
    |> Enum.map(&Card.to_engine!/1)
  end

  @doc "The set as JSON, in the layout of `priv/card_sets/*.json`."
  @spec export(CardSet.t()) :: String.t()
  def export(%CardSet{} = set), do: CardSetFile.encode(set.name, engine_cards(set))
end
