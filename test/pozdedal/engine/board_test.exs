defmodule Pozdedal.Engine.BoardTest do
  use ExUnit.Case, async: true

  alias Pozdedal.Engine.{Board, Card}

  defp card(id, ascii), do: Card.from_ascii(id, ascii)

  defp cross(id, t \\ nil) do
    mid = if t, do: Atom.to_string(t), else: "."
    card(id, "#.#\n.#{mid}.\n#.#")
  end

  defp walled(id, t \\ nil) do
    mid = if t, do: Atom.to_string(t), else: "."
    card(id, "###\n##{mid}#\n###")
  end

  defp board(tiles) do
    Enum.reduce(tiles, Board.new(), fn {pos, card}, b -> Board.put(b, pos, card, 0) end)
  end

  describe "place/4" do
    setup do
      %{board: board([{{0, 0}, cross(:a)}])}
    end

    test "accepts a card whose path continues into a neighbour", %{board: b} do
      assert {:ok, b} = Board.place(b, {1, 0}, cross(:b), 0)
      assert Board.at(b, {1, 0}).id == :b
    end

    test "rejects an occupied position", %{board: b} do
      assert {:error, :occupied} = Board.place(b, {0, 0}, cross(:b), 0)
    end

    test "rejects a position touching only by a corner", %{board: b} do
      assert {:error, :not_adjacent} = Board.place(b, {1, 1}, cross(:b), 0)
    end

    test "rejects a card whose paths all end in walls", %{board: b} do
      assert {:error, :no_path_connection} = Board.place(b, {1, 0}, walled(:b), 0)
    end

    test "one continuing path is enough, mismatches elsewhere are fine" do
      # a above, walled c to the right of where we lay: our east opening hits
      # c's wall, but the north link to a continues
      b = board([{{0, 0}, cross(:a)}, {{1, 1}, walled(:c)}])
      north_east = card(:n, "#.#\n#..\n###")
      assert {:ok, _} = Board.place(b, {0, 1}, north_east, 0)
    end

    test "rotation is applied before checking", %{board: b} do
      only_west = card(:w, "###\n..#\n###")
      # to the right of a, the card needs a west opening: rotation 0 works
      assert {:ok, _} = Board.place(b, {1, 0}, only_west, 0)
      # rotated a half turn the opening faces east: no connection
      assert {:error, :no_path_connection} = Board.place(b, {1, 0}, only_west, 2)
      # below a, the card needs a north opening: one quarter turn clockwise puts west on north
      assert {:ok, _} = Board.place(b, {0, 1}, only_west, 1)
    end
  end

  describe "connected?/1" do
    test "an empty board and a single card are one clump" do
      assert Board.connected?(Board.new())
      assert Board.connected?(board([{{0, 0}, cross(:a)}]))
    end

    test "corner-only contact is not connected" do
      refute Board.connected?(board([{{0, 0}, cross(:a)}, {{1, 1}, cross(:b)}]))
    end

    test "side contact is connected" do
      assert Board.connected?(
               board([{{0, 0}, cross(:a)}, {{1, 0}, cross(:b)}, {{1, 1}, cross(:c)}])
             )
    end
  end

  describe "legal_placements/2" do
    test "lists every position and rotation that may be laid" do
      b = board([{{0, 0}, cross(:a)}])
      only_west = card(:w, "###\n..#\n###")
      placements = Board.legal_placements(b, only_west)

      # the opening must face a: west when right of a (rot 0), north when below (rot 1),
      # east when left (rot 2), south when above (rot 3)
      assert MapSet.new(placements) ==
               MapSet.new([{{1, 0}, 0}, {{0, 1}, 1}, {{-1, 0}, 2}, {{0, -1}, 3}])
    end
  end

  describe "validate_harvest/3" do
    # Layout (positions as {col,row}):
    #   A(0,0) — B(1,0)        A and B hold :k, linked by the middle row
    #   L(0,1)                 L was just laid below A, holds :k at its top
    setup do
      laid = card(:l, "#k#\n...\n#.#")

      b =
        board([
          {{0, 0}, cross(:a, :k)},
          {{1, 0}, cross(:b, :k)},
          {{0, 1}, laid}
        ])

      %{board: b}
    end

    test "accepts a reachable matching card and names the source treasure", %{board: b} do
      assert {:ok, :k} = Board.validate_harvest(b, {0, 1}, [{1, 0}])
    end

    test "reachability is judged before removal, so a target may sit on the path to another",
         %{board: b} do
      assert {:ok, :k} = Board.validate_harvest(b, {0, 1}, [{0, 0}, {1, 0}])
    end

    test "rejects a removal that leaves cards touching only by corners", %{board: b} do
      assert {:error, :breaks_clump} = Board.validate_harvest(b, {0, 1}, [{0, 0}])
    end

    test "rejects taking the card just laid", %{board: b} do
      assert {:error, :cannot_take_laid_card} = Board.validate_harvest(b, {0, 1}, [{0, 1}])
    end

    test "rejects empty claims and positions off the board", %{board: b} do
      assert {:error, :no_targets} = Board.validate_harvest(b, {0, 1}, [])
      assert {:error, {:not_on_board, {5, 5}}} = Board.validate_harvest(b, {0, 1}, [{5, 5}])
    end

    test "rejects a matching card that no path reaches", %{board: b} do
      b = Board.put(b, {1, 1}, walled(:w, :k), 0)
      assert {:error, {:unreachable, {1, 1}}} = Board.validate_harvest(b, {0, 1}, [{1, 1}])
    end

    test "rejects a card without the laid card's treasure", %{board: b} do
      b = Board.put(b, {1, 1}, cross(:c, :c), 0)
      assert {:error, :no_common_treasure} = Board.validate_harvest(b, {0, 1}, [{1, 1}])
    end

    test "all targets must match the same treasure of the laid card" do
      laid = card(:l, "#k#\n...\n#c#")

      b =
        board([
          {{0, 0}, cross(:a, :k)},
          {{0, 1}, laid},
          {{0, 2}, cross(:b, :c)}
        ])

      assert {:ok, :k} = Board.validate_harvest(b, {0, 1}, [{0, 0}])
      assert {:ok, :c} = Board.validate_harvest(b, {0, 1}, [{0, 2}])
      assert {:error, :no_common_treasure} = Board.validate_harvest(b, {0, 1}, [{0, 0}, {0, 2}])
    end
  end

  test "remove/2 takes cards off the board" do
    b = board([{{0, 0}, cross(:a)}, {{1, 0}, cross(:b)}])
    b = Board.remove(b, [{1, 0}])
    assert Board.at(b, {1, 0}) == nil
    assert Board.at(b, {0, 0}).id == :a
  end
end
