defmodule Pozdedal.Engine.Board do
  @moduledoc """
  The table: cards laid on a grid of positions `{col, row}` (row grows
  downwards). Cards are stored already rotated.

  Every card cell gets a global coordinate `{col * size + x, row * size + y}`,
  so corridors that continue from one card into the next are simply adjacent
  path cells, and reachability is a flood fill over all of them.
  """

  alias Pozdedal.Engine.Card

  defstruct tiles: %{}

  @type pos :: {integer(), integer()}
  @type t :: %__MODULE__{tiles: %{pos() => Card.t()}}

  @sides [{1, 0}, {-1, 0}, {0, 1}, {0, -1}]

  @spec new() :: t()
  def new, do: %__MODULE__{}

  @spec at(t(), pos()) :: Card.t() | nil
  def at(board, pos), do: Map.get(board.tiles, pos)

  @spec positions(t()) :: [pos()]
  def positions(board), do: Map.keys(board.tiles)

  @doc "Puts a card without checking any rule (used for the starting cards)."
  @spec put(t(), pos(), Card.t(), integer()) :: t()
  def put(board, pos, card, rotation) do
    %{board | tiles: Map.put(board.tiles, pos, Card.rotate(card, rotation))}
  end

  @spec remove(t(), [pos()]) :: t()
  def remove(board, positions), do: %{board | tiles: Map.drop(board.tiles, positions)}

  @doc "Lays a card if the placement rules allow it."
  @spec place(t(), pos(), Card.t(), integer()) ::
          {:ok, t()} | {:error, :occupied | :not_adjacent | :no_path_connection}
  def place(board, pos, card, rotation) do
    cond do
      Map.has_key?(board.tiles, pos) -> {:error, :occupied}
      neighbours(board, pos) == [] -> {:error, :not_adjacent}
      true -> check_path_connection(board, pos, Card.rotate(card, rotation))
    end
  end

  defp check_path_connection(board, pos, rotated) do
    connects? =
      Enum.any?(@sides, fn side ->
        case at(board, step(pos, side)) do
          nil -> false
          neighbour -> edges_meet?(rotated, neighbour, side)
        end
      end)

    if connects?,
      do: {:ok, %{board | tiles: Map.put(board.tiles, pos, rotated)}},
      else: {:error, :no_path_connection}
  end

  # True when a path cell on `card`'s edge facing `side` touches a path cell
  # on the facing edge of `neighbour`.
  defp edges_meet?(card, neighbour, side) do
    last = card.size - 1

    Enum.any?(0..last, fn i ->
      {mine, theirs} =
        case side do
          {1, 0} -> {{last, i}, {0, i}}
          {-1, 0} -> {{0, i}, {last, i}}
          {0, 1} -> {{i, last}, {i, 0}}
          {0, -1} -> {{i, 0}, {i, last}}
        end

      MapSet.member?(card.paths, mine) and MapSet.member?(neighbour.paths, theirs)
    end)
  end

  @doc "Every `{pos, rotation}` at which `card` may legally be laid."
  @spec legal_placements(t(), Card.t()) :: [{pos(), 0..3}]
  def legal_placements(board, card) do
    for pos <- frontier(board),
        rotation <- 0..3,
        match?({:ok, _}, place(board, pos, card, rotation)),
        do: {pos, rotation}
  end

  @doc "Empty positions sharing a side with at least one card."
  @spec frontier(t()) :: [pos()]
  def frontier(board) do
    board.tiles
    |> Map.keys()
    |> Enum.flat_map(fn pos -> Enum.map(@sides, &step(pos, &1)) end)
    |> Enum.uniq()
    |> Enum.reject(&Map.has_key?(board.tiles, &1))
    |> Enum.sort()
  end

  @doc "True when all cards form one clump joined by their sides."
  @spec connected?(t()) :: boolean()
  def connected?(%__MODULE__{tiles: tiles}) when map_size(tiles) == 0, do: true

  def connected?(board) do
    [start | _] = Map.keys(board.tiles)
    reached = flood([start], MapSet.new([start]), &neighbours(board, &1))
    MapSet.size(reached) == map_size(board.tiles)
  end

  @doc """
  Checks a harvest claim: the cards at `targets` are to be taken thanks to the
  card just laid at `laid_pos`. Returns the treasure kind traced from.

  All targets must carry the same treasure kind as one treasure of the laid
  card, each must be reachable by path from it on the current board, and the
  board must still be one clump once all targets are removed.
  """
  @spec validate_harvest(t(), pos(), [pos()]) ::
          {:ok, atom()}
          | {:error,
             :no_targets
             | :cannot_take_laid_card
             | {:not_on_board, pos()}
             | :no_common_treasure
             | {:unreachable, pos()}
             | :breaks_clump}
  def validate_harvest(board, laid_pos, targets) do
    targets = Enum.uniq(targets)

    with :ok <- check_targets(board, laid_pos, targets),
         {:ok, kind} <- find_source(board, laid_pos, targets) do
      if connected?(remove(board, targets)), do: {:ok, kind}, else: {:error, :breaks_clump}
    end
  end

  defp check_targets(_board, _laid_pos, []), do: {:error, :no_targets}

  defp check_targets(board, laid_pos, targets) do
    cond do
      laid_pos in targets -> {:error, :cannot_take_laid_card}
      missing = Enum.find(targets, &(at(board, &1) == nil)) -> {:error, {:not_on_board, missing}}
      true -> :ok
    end
  end

  defp find_source(board, laid_pos, targets) do
    laid = at(board, laid_pos)

    shared =
      laid
      |> Card.treasure_kinds()
      |> Enum.filter(fn kind ->
        Enum.all?(targets, &(kind in Card.treasure_kinds(at(board, &1))))
      end)
      |> Enum.sort()

    results = Enum.map(shared, &unreachable_targets(board, laid_pos, targets, &1))

    case Enum.find(results, fn {_kind, unreachable} -> unreachable == [] end) do
      {kind, []} -> {:ok, kind}
      nil when shared == [] -> {:error, :no_common_treasure}
      nil -> {:error, {:unreachable, results |> hd() |> elem(1) |> hd()}}
    end
  end

  defp unreachable_targets(board, laid_pos, targets, kind) do
    reached = reached_cells(board, laid_pos, kind)
    {kind, Enum.reject(targets, &treasure_reached?(board, reached, &1, kind))}
  end

  @doc """
  The cards (other than the laid one) whose `kind` treasure a path reaches
  from a `kind` treasure of the card at `laid_pos`.
  """
  @spec reachable_cards(t(), pos(), atom()) :: [pos()]
  def reachable_cards(board, laid_pos, kind) do
    reached = reached_cells(board, laid_pos, kind)

    for {pos, _card} <- Enum.sort(board.tiles),
        pos != laid_pos,
        treasure_reached?(board, reached, pos, kind),
        do: pos
  end

  defp reached_cells(board, laid_pos, kind) do
    paths = global_paths(board)
    sources = treasure_cells(laid_pos, at(board, laid_pos), kind)

    flood(sources, MapSet.new(sources), fn cell ->
      @sides |> Enum.map(&step(cell, &1)) |> Enum.filter(&MapSet.member?(paths, &1))
    end)
  end

  defp treasure_reached?(board, reached, pos, kind) do
    pos |> treasure_cells(at(board, pos), kind) |> Enum.any?(&MapSet.member?(reached, &1))
  end

  # -- geometry ---------------------------------------------------------------

  defp neighbours(board, pos) do
    @sides |> Enum.map(&step(pos, &1)) |> Enum.filter(&Map.has_key?(board.tiles, &1))
  end

  defp step({a, b}, {da, db}), do: {a + da, b + db}

  defp to_global({col, row}, size, {x, y}), do: {col * size + x, row * size + y}

  defp global_cells(pos, card), do: Enum.map(card.paths, &to_global(pos, card.size, &1))

  defp treasure_cells(pos, card, kind) do
    for {cell, ^kind} <- card.treasures, do: to_global(pos, card.size, cell)
  end

  defp global_paths(board) do
    for {pos, card} <- board.tiles, cell <- global_cells(pos, card), into: MapSet.new(), do: cell
  end

  # Breadth-first flood fill from `frontier`, `next` lists the neighbours of a node.
  defp flood([], seen, _next), do: seen

  defp flood(frontier, seen, next) do
    new =
      frontier
      |> Enum.flat_map(next)
      |> Enum.uniq()
      |> Enum.reject(&MapSet.member?(seen, &1))

    flood(new, Enum.into(new, seen), next)
  end
end
