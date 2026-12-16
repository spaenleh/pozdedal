defmodule Pozdedal.Engine.CardTest do
  use ExUnit.Case, async: true

  alias Pozdedal.Engine.Card

  describe "from_ascii/2" do
    test "parses paths, walls and treasures" do
      card =
        Card.from_ascii(:c1, """
        #k#
        ...
        #c#
        """)

      assert card.id == :c1
      assert card.size == 3
      assert MapSet.member?(card.paths, {1, 0})
      assert MapSet.member?(card.paths, {0, 1})
      refute MapSet.member?(card.paths, {0, 0})
      assert card.treasures == %{{1, 0} => :k, {1, 2} => :c}
      # treasure cells are path cells
      assert MapSet.member?(card.paths, {1, 2})
    end

    test "rejects non-square grids" do
      assert_raise ArgumentError, fn -> Card.from_ascii(:bad, "##\n#") end
    end
  end

  describe "rotate/2" do
    setup do
      %{
        card:
          Card.from_ascii(:c, """
          a..
          ###
          ###
          """)
      }
    end

    test "0 quarter turns is identity", %{card: card} do
      assert Card.rotate(card, 0) == card
    end

    test "one quarter turn is clockwise", %{card: card} do
      rotated = Card.rotate(card, 1)
      # top row becomes right column
      assert rotated.paths == MapSet.new([{2, 0}, {2, 1}, {2, 2}])
      assert rotated.treasures == %{{2, 0} => :a}
    end

    test "four quarter turns is identity", %{card: card} do
      assert Card.rotate(card, 4) == card
      assert card |> Card.rotate(1) |> Card.rotate(3) == card
    end
  end

  test "treasure_kinds/1 lists the kinds on a card" do
    card = Card.from_ascii(:c, "k.\n.c")
    assert Card.treasure_kinds(card) == MapSet.new([:k, :c])
  end
end
