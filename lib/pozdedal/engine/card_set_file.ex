defmodule Pozdedal.Engine.CardSetFile do
  @moduledoc """
  Reads and writes card sets as JSON:

      {"name": "Original", "size": 5,
       "cards": [{"id": "o01", "treasures": ["map", "dagger"],
                  "rows": ["#####", "...1#", "#.#.#", "#2#..", "#.###"]}]}

  See `Pozdedal.Engine.Card.from_rows/3` for the row format.
  """

  alias Pozdedal.Engine.Card

  @type t :: %{name: String.t(), size: pos_integer(), cards: [Card.t()]}

  @spec original_path() :: String.t()
  def original_path, do: Application.app_dir(:pozdedal, "priv/card_sets/original.json")

  @spec load(String.t()) :: {:ok, t()} | {:error, String.t()}
  def load(path) do
    with {:ok, json} <- File.read(path),
         {:ok, data} <- Jason.decode(json) do
      decode(data)
    else
      {:error, %Jason.DecodeError{} = e} -> {:error, Exception.message(e)}
      {:error, reason} -> {:error, "cannot read #{path}: #{inspect(reason)}"}
    end
  end

  @spec decode(map()) :: {:ok, t()} | {:error, String.t()}
  def decode(%{"name" => name, "size" => size, "cards" => cards}) do
    cards
    |> Enum.reduce_while({:ok, []}, fn %{"id" => id, "rows" => rows, "treasures" => ts},
                                       {:ok, acc} ->
      case Card.from_rows(id, rows, ts) do
        {:ok, %Card{size: ^size} = card} -> {:cont, {:ok, [card | acc]}}
        {:ok, _} -> {:halt, {:error, "card #{id}: size differs from the set"}}
        {:error, msg} -> {:halt, {:error, "card #{id}: #{msg}"}}
      end
    end)
    |> case do
      {:ok, cards} -> {:ok, %{name: name, size: size, cards: Enum.reverse(cards)}}
      error -> error
    end
  end

  def decode(_), do: {:error, "expected name, size and cards"}

  @doc "Encodes a set as JSON in the same layout as the files, one card per line."
  @spec encode(String.t(), [Card.t()]) :: String.t()
  def encode(name, [first | _] = cards) do
    lines =
      Enum.map_join(cards, ",\n", fn card ->
        {rows, treasures} = Card.to_rows(card)

        ~s(    {"id": #{Jason.encode!(card.id)}, "treasures": #{list(treasures)}, "rows": #{list(rows)}})
      end)

    """
    {
      "name": #{Jason.encode!(name)},
      "size": #{first.size},
      "cards": [
    #{lines}
      ]
    }
    """
  end

  defp list(items), do: "[" <> Enum.map_join(items, ", ", &Jason.encode!/1) <> "]"
end
