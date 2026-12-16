defmodule Pozdedal.Engine.Generator do
  @moduledoc """
  Generates a random card set from a seed, so the same seed and options
  always give the same cards.

  Each 5×5 card gets 2 to 4 doors (path cells on the border, never in a
  corner, at most one per side) joined by random corridors through the
  inside; sometimes the doors are split into two separate corridors, and a
  dead end may branch off. Treasures sit on distinct path cells, inside the
  border when there is room. Treasure kinds are dealt so every kind appears
  about equally often and no card holds the same kind twice.
  """

  alias Pozdedal.Engine.{Card, Treasures}

  @size 5
  @last @size - 1
  @sides [:top, :right, :bottom, :left]

  @type opts :: [count: pos_integer(), treasures: 1..3, kinds: pos_integer()]

  @doc """
  `count` cards (default 50) with `treasures` treasures each (default 2),
  using the first `kinds` treasure kinds after a seeded shuffle (default 25,
  at most the number of known kinds and at least `treasures`).
  """
  @spec generate(integer(), opts()) :: [Card.t()]
  def generate(seed, opts \\ []) do
    count = Keyword.get(opts, :count, 50)
    per_card = Keyword.get(opts, :treasures, 2)
    all = Treasures.kinds()
    n_kinds = opts |> Keyword.get(:kinds, length(all)) |> max(per_card) |> min(length(all))

    rng = :rand.seed_s(:exsss, seed)
    {kinds, rng} = shuffle(all, rng)
    kinds = Enum.take(kinds, n_kinds)
    {kind_lists, rng} = deal_kinds(count, per_card, kinds, rng)

    {cards, _rng} =
      kind_lists
      |> Enum.with_index(1)
      |> Enum.map_reduce(rng, fn {card_kinds, i}, rng ->
        id = "g" <> String.pad_leading(Integer.to_string(i), 2, "0")
        card(id, card_kinds, rng)
      end)

    cards
  end

  # -- treasure kinds -----------------------------------------------------------

  # For each card, the `per_card` least used kinds so far (random among ties).
  defp deal_kinds(count, per_card, kinds, rng) do
    {lists, {_counts, rng}} =
      Enum.map_reduce(1..count//1, {Map.new(kinds, &{&1, 0}), rng}, fn _, {counts, rng} ->
        {keyed, rng} = Enum.map_reduce(kinds, rng, fn k, rng -> rand_key(k, counts[k], rng) end)
        picked = keyed |> Enum.sort() |> Enum.take(per_card) |> Enum.map(&elem(&1, 2))
        {picked, {Enum.reduce(picked, counts, &Map.update!(&2, &1, fn c -> c + 1 end)), rng}}
      end)

    {lists, rng}
  end

  defp rand_key(kind, used, rng) do
    {r, rng} = :rand.uniform_s(rng)
    {{used, r, kind}, rng}
  end

  # -- one card -----------------------------------------------------------------

  defp card(id, kinds, rng) do
    {n_doors, rng} = between(2, 4, rng)
    {sides, rng} = shuffle(@sides, rng)
    {doors, rng} = sides |> Enum.take(n_doors) |> Enum.map_reduce(rng, &door/2)
    {split?, rng} = chance(0.3, rng)

    groups =
      if split? and n_doors == 4,
        do: [Enum.take(doors, 2), Enum.drop(doors, 2)],
        else: [doors]

    {paths, rng} =
      Enum.reduce(groups, {MapSet.new(), rng}, fn group, {paths, rng} ->
        {cells, rng} = join(group, rng)
        {MapSet.union(paths, cells), rng}
      end)

    {paths, rng} = maybe_dead_end(paths, rng)
    {treasures, rng} = place_treasures(paths, kinds, rng)

    {%Card{id: id, size: @size, paths: paths, treasures: treasures}, rng}
  end

  # A door on `side` and the inside cell just behind it.
  defp door(side, rng) do
    {i, rng} = between(1, @last - 1, rng)

    cell =
      case side do
        :top -> {i, 0}
        :bottom -> {i, @last}
        :left -> {0, i}
        :right -> {@last, i}
      end

    {cell, rng}
  end

  defp inside({x, y}), do: {clamp(x), clamp(y)}
  defp clamp(v), do: v |> max(1) |> min(@last - 1)

  # Corridors from the first door to each other door, wandering through the
  # inside 3×3 (each step moves one axis towards the goal, chosen at random).
  defp join([first | rest], rng) do
    start = MapSet.new([first, inside(first)])

    Enum.reduce(rest, {start, rng}, fn door, {cells, rng} ->
      {walk, rng} = walk(inside(first), inside(door), rng)
      {cells |> MapSet.union(MapSet.new(walk)) |> MapSet.put(door), rng}
    end)
  end

  defp walk(goal, goal, rng), do: {[goal], rng}

  defp walk({x, y} = from, {gx, gy} = goal, rng) do
    {horizontal?, rng} = chance(0.5, rng)

    next =
      cond do
        x == gx -> {x, y + sign(gy - y)}
        y == gy -> {x + sign(gx - x), y}
        horizontal? -> {x + sign(gx - x), y}
        true -> {x, y + sign(gy - y)}
      end

    {rest, rng} = walk(next, goal, rng)
    {[from | rest], rng}
  end

  defp sign(n) when n > 0, do: 1
  defp sign(n) when n < 0, do: -1
  defp sign(0), do: 0

  # Sometimes a short dead end off an inside path cell, staying inside.
  defp maybe_dead_end(paths, rng) do
    {add?, rng} = chance(0.4, rng)

    spots =
      for {x, y} = cell <- Enum.sort(paths),
          cell == inside(cell),
          {dx, dy} <- [{1, 0}, {-1, 0}, {0, 1}, {0, -1}],
          next = {x + dx, y + dy},
          next == inside(next),
          not MapSet.member?(paths, next),
          do: next

    if add? and spots != [] do
      {i, rng} = between(0, length(spots) - 1, rng)
      {MapSet.put(paths, Enum.at(spots, i)), rng}
    else
      {paths, rng}
    end
  end

  defp place_treasures(paths, kinds, rng) do
    sorted = Enum.sort(paths)
    {inner, border} = Enum.split_with(sorted, &(&1 == inside(&1)))
    {inner, rng} = shuffle(inner, rng)
    {border, rng} = shuffle(border, rng)
    cells = Enum.take(inner ++ border, length(kinds))
    {Map.new(Enum.zip(cells, kinds)), rng}
  end

  # -- randomness -------------------------------------------------------------

  defp between(lo, hi, rng) do
    {n, rng} = :rand.uniform_s(hi - lo + 1, rng)
    {lo + n - 1, rng}
  end

  defp chance(p, rng) do
    {r, rng} = :rand.uniform_s(rng)
    {r < p, rng}
  end

  defp shuffle(list, rng) do
    {keyed, rng} =
      Enum.map_reduce(list, rng, fn item, rng ->
        {r, rng} = :rand.uniform_s(rng)
        {{r, item}, rng}
      end)

    {keyed |> Enum.sort() |> Enum.map(&elem(&1, 1)), rng}
  end
end
