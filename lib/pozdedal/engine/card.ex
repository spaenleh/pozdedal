defmodule Pozdedal.Engine.Card do
  @moduledoc """
  A card is a square grid of `size` × `size` cells. `paths` holds the
  coordinates `{x, y}` (x to the right, y downwards) of corridor cells; every
  other cell is wall. `treasures` maps a path cell to a treasure kind.
  """

  @enforce_keys [:id, :size, :paths, :treasures]
  defstruct [:id, :size, :paths, :treasures]

  @type cell :: {non_neg_integer(), non_neg_integer()}
  @type t :: %__MODULE__{
          id: term(),
          size: pos_integer(),
          paths: MapSet.t(cell()),
          treasures: %{cell() => atom()}
        }

  @doc """
  Builds a card from ASCII art: `#` is wall, `.` is path, and a letter is a
  treasure on a path cell (the treasure kind is the lowercase letter as an atom).
  """
  @spec from_ascii(term(), String.t()) :: t()
  def from_ascii(id, ascii) do
    rows =
      ascii
      |> String.split("\n", trim: true)
      |> Enum.map(&(&1 |> String.trim() |> String.graphemes()))

    size = length(rows)

    unless Enum.all?(rows, &(length(&1) == size)) do
      raise ArgumentError, "card #{inspect(id)} is not a square grid"
    end

    cells =
      for {row, y} <- Enum.with_index(rows), {char, x} <- Enum.with_index(row), do: {{x, y}, char}

    paths = for {cell, char} <- cells, char != "#", into: MapSet.new(), do: cell

    treasures =
      for {cell, char} <- cells, char not in ["#", "."], into: %{} do
        {cell, char |> String.downcase() |> String.to_atom()}
      end

    %__MODULE__{id: id, size: size, paths: paths, treasures: treasures}
  end

  @doc "Rotates the card clockwise by `quarter_turns` × 90°."
  @spec rotate(t(), integer()) :: t()
  def rotate(card, quarter_turns) do
    case Integer.mod(quarter_turns, 4) do
      0 -> card
      n -> Enum.reduce(1..n, card, fn _, c -> rotate_once(c) end)
    end
  end

  defp rotate_once(%__MODULE__{size: size} = card) do
    turn = fn {x, y} -> {size - 1 - y, x} end

    %{
      card
      | paths: MapSet.new(card.paths, turn),
        treasures: Map.new(card.treasures, fn {cell, t} -> {turn.(cell), t} end)
    }
  end

  @spec treasure_kinds(t()) :: MapSet.t(atom())
  def treasure_kinds(card), do: card.treasures |> Map.values() |> MapSet.new()
end
