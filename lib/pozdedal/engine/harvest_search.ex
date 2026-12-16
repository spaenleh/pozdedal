defmodule Pozdedal.Engine.HarvestSearch do
  @moduledoc """
  Finds the valid harvests after a card is laid, for Easy mode hints and the
  bot. "Valid" means what `Pozdedal.Engine.Board.validate_harvest/3` accepts.

  For each treasure kind of the laid card the candidates are the other cards
  whose treasure of that kind a path reaches. Any group of candidates of one
  kind passes the treasure and path checks, so only the one-clump rule is
  left to try. A kind sits on a handful of cards, so groups are enumerated
  exhaustively; past `@max_exhaustive` candidates the search instead grows
  one group greedily (it may then miss some harvests).
  """

  alias Pozdedal.Engine.{Board, Card}

  @max_exhaustive 12

  @doc "The largest valid harvest (target positions, sorted), or `[]` when none exists."
  @spec best(Board.t(), Board.pos()) :: [Board.pos()]
  def best(board, laid_pos) do
    case Board.at(board, laid_pos) do
      nil ->
        []

      laid ->
        laid
        |> Card.treasure_kinds()
        |> Enum.sort()
        |> Enum.map(&largest_group(board, Board.reachable_cards(board, laid_pos, &1)))
        |> Enum.max_by(&length/1, fn -> [] end)
    end
  end

  # Stops at the first (largest) valid group instead of listing them all.
  defp largest_group(board, cands) when length(cands) <= @max_exhaustive do
    Enum.find_value(length(cands)..1//-1, [], fn size ->
      cands
      |> combinations(size)
      |> Enum.find(&Board.connected?(Board.remove(board, &1)))
      |> case do
        nil -> nil
        group -> Enum.sort(group)
      end
    end)
  end

  defp largest_group(board, cands), do: board |> groups_for_kind(cands) |> List.first([])

  @doc "Every card that belongs to at least one valid harvest."
  @spec harvestable(Board.t(), Board.pos()) :: MapSet.t(Board.pos())
  def harvestable(board, laid_pos) do
    board |> valid_groups(laid_pos) |> List.flatten() |> MapSet.new()
  end

  @doc "Valid harvests (each a sorted list of positions), largest first."
  @spec valid_groups(Board.t(), Board.pos()) :: [[Board.pos()]]
  def valid_groups(board, laid_pos) do
    case Board.at(board, laid_pos) do
      nil ->
        []

      laid ->
        laid
        |> Card.treasure_kinds()
        |> Enum.sort()
        |> Enum.flat_map(&groups_for_kind(board, Board.reachable_cards(board, laid_pos, &1)))
        |> Enum.uniq()
        |> Enum.sort_by(&(-length(&1)))
    end
  end

  defp groups_for_kind(_board, []), do: []

  defp groups_for_kind(board, cands) when length(cands) <= @max_exhaustive do
    for size <- length(cands)..1//-1,
        group <- combinations(cands, size),
        Board.connected?(Board.remove(board, group)),
        do: Enum.sort(group)
  end

  defp groups_for_kind(board, cands) do
    group =
      Enum.reduce(cands, [], fn pos, group ->
        if Board.connected?(Board.remove(board, [pos | group])), do: [pos | group], else: group
      end)

    if group == [], do: [], else: [Enum.sort(group)]
  end

  defp combinations(_list, 0), do: [[]]
  defp combinations([], _size), do: []

  defp combinations([head | tail], size),
    do: Enum.map(combinations(tail, size - 1), &[head | &1]) ++ combinations(tail, size)
end
