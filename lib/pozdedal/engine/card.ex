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

  @doc """
  Builds a card from stored rows: `#` is wall, `.` is path, and a digit `n`
  marks a path cell holding the n-th treasure of `treasures` (kind names).
  Every treasure must be marked exactly once.
  """
  @spec from_rows(term(), [String.t()], [String.t() | atom()]) ::
          {:ok, t()} | {:error, String.t()}
  def from_rows(id, rows, treasures) do
    grid = Enum.map(rows, &String.graphemes/1)
    size = length(grid)
    markers = for i <- 1..length(treasures)//1, do: Integer.to_string(i)

    cells =
      for {row, y} <- Enum.with_index(grid), {char, x} <- Enum.with_index(row), do: {{x, y}, char}

    marked = for {cell, char} <- cells, char not in ["#", "."], do: {char, cell}

    with :ok <- check(size > 0 and Enum.all?(grid, &(length(&1) == size)), "not a square grid"),
         :ok <- check(Enum.all?(marked, fn {c, _} -> c in markers end), "unknown cell symbol"),
         :ok <-
           check(
             Enum.sort(Enum.map(marked, &elem(&1, 0))) == markers,
             "each treasure must be placed once"
           ),
         {:ok, kinds} <- parse_kinds(treasures) do
      paths = for {cell, char} <- cells, char != "#", into: MapSet.new(), do: cell
      by_marker = Map.new(marked)

      treasure_map =
        markers
        |> Enum.zip(kinds)
        |> Map.new(fn {m, kind} -> {Map.fetch!(by_marker, m), kind} end)

      {:ok, %__MODULE__{id: id, size: size, paths: paths, treasures: treasure_map}}
    end
  end

  @doc "The inverse of `from_rows/3`: `{rows, treasure_kinds}`, treasures numbered in reading order."
  @spec to_rows(t()) :: {[String.t()], [atom()]}
  def to_rows(card) do
    ordered = Enum.sort_by(card.treasures, fn {{x, y}, _} -> {y, x} end)
    numbers = ordered |> Enum.with_index(1) |> Map.new(fn {{cell, _}, i} -> {cell, i} end)

    rows =
      for y <- 0..(card.size - 1) do
        for x <- 0..(card.size - 1), into: "" do
          cond do
            n = numbers[{x, y}] -> Integer.to_string(n)
            MapSet.member?(card.paths, {x, y}) -> "."
            true -> "#"
          end
        end
      end

    {rows, Enum.map(ordered, &elem(&1, 1))}
  end

  defp check(true, _message), do: :ok
  defp check(false, message), do: {:error, message}

  defp parse_kinds(names) do
    Enum.reduce_while(names, {:ok, []}, fn name, {:ok, acc} ->
      case Pozdedal.Engine.Treasures.parse(name) do
        {:ok, kind} -> {:cont, {:ok, acc ++ [kind]}}
        :error -> {:halt, {:error, "unknown treasure #{inspect(name)}"}}
      end
    end)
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
