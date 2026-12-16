defmodule Pozdedal.Engine.HarvestSearchTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Pozdedal.Engine.{Board, Card, HarvestSearch}

  defp card(id, ascii), do: Card.from_ascii(id, ascii)

  defp cross(id, t), do: card(id, "#.#\n.#{t}.\n#.#")

  defp walled(id, t), do: card(id, "###\n##{t}#\n###")

  defp board(tiles) do
    Enum.reduce(tiles, Board.new(), fn {pos, card}, b -> Board.put(b, pos, card, 0) end)
  end

  # A(0,0) — B(1,0) both hold :k; L(0,1) was laid below A with :k on top.
  # Taking A alone would leave L and B touching only by a corner.
  setup do
    %{
      board:
        board([
          {{0, 0}, cross(:a, :k)},
          {{1, 0}, cross(:b, :k)},
          {{0, 1}, card(:l, "#k#\n...\n#.#")}
        ])
    }
  end

  test "best/2 finds the largest valid group", %{board: b} do
    assert HarvestSearch.best(b, {0, 1}) == [{0, 0}, {1, 0}]
  end

  test "harvestable/2 includes a card that is only valid together with others", %{board: b} do
    assert HarvestSearch.harvestable(b, {0, 1}) == MapSet.new([{0, 0}, {1, 0}])
    assert HarvestSearch.valid_groups(b, {0, 1}) == [[{0, 0}, {1, 0}], [{1, 0}]]
  end

  test "unreachable or non-matching cards are never proposed", %{board: b} do
    b =
      b
      |> Board.put({1, 1}, walled(:w, :k), 0)
      |> Board.put({-1, 1}, cross(:c, :c), 0)

    refute {1, 1} in HarvestSearch.harvestable(b, {0, 1})
    refute {-1, 1} in HarvestSearch.harvestable(b, {0, 1})
  end

  test "nothing to harvest gives empty results" do
    b = board([{{0, 0}, cross(:a, :x)}, {{0, 1}, cross(:l, :k)}])
    assert HarvestSearch.best(b, {0, 1}) == []
    assert HarvestSearch.harvestable(b, {0, 1}) == MapSet.new()
  end

  @kinds [:a, :b, :c]

  defp card_gen do
    gen all mask <- list_of(boolean(), length: 9),
            t1 <- member_of(@kinds),
            t2 <- member_of(@kinds) do
      paths =
        for {true, i} <- Enum.with_index(mask),
            into: MapSet.new([{0, 0}, {1, 1}]),
            do: {rem(i, 3), div(i, 3)}

      %Card{id: make_ref(), size: 3, paths: paths, treasures: %{{0, 0} => t1, {1, 1} => t2}}
    end
  end

  defp grid_gen do
    gen all cards <- list_of(card_gen(), length: 9),
            keep <- list_of(frequency([{4, constant(true)}, {1, constant(false)}]), length: 9),
            laid <- integer(0..8) do
      positions = for r <- 0..2, c <- 0..2, do: {c, r}

      tiles =
        positions
        |> Enum.zip(cards)
        |> Enum.zip(keep)
        |> Enum.filter(fn {{pos, _}, k} -> k or pos == Enum.at(positions, laid) end)
        |> Enum.map(&elem(&1, 0))

      {board(tiles), Enum.at(positions, laid)}
    end
  end

  property "every group found is accepted by validate_harvest/3" do
    check all {b, laid} <- grid_gen(), max_runs: 300 do
      if Board.connected?(b) do
        groups = HarvestSearch.valid_groups(b, laid)

        for group <- groups do
          assert {:ok, _} = Board.validate_harvest(b, laid, group)
        end

        assert length(HarvestSearch.best(b, laid)) == length(List.first(groups, []))
      end
    end
  end
end
