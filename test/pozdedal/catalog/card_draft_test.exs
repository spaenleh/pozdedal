defmodule Pozdedal.Catalog.CardDraftTest do
  use ExUnit.Case, async: true

  alias Pozdedal.Catalog.CardDraft

  setup do
    %{
      draft:
        CardDraft.new(%{
          code: "x",
          rows: ["#####", "...1#", "#.#.#", "#2#..", "#.###"],
          treasures: [:map, :dagger]
        })
    }
  end

  test "toggle flips walls and paths but never removes a treasure", %{draft: d} do
    assert CardDraft.toggle(d, 0, 0).rows |> hd() == ".####"
    assert CardDraft.toggle(d, 0, 1).rows |> Enum.at(1) == "#..1#"
    assert CardDraft.toggle(d, 3, 1) == d
  end

  test "place moves a treasure, opening a wall if needed", %{draft: d} do
    d = CardDraft.place(d, 1, 2, 2)
    assert d.rows == ["#####", "....#", "#.1.#", "#2#..", "#.###"]
    assert {:ok, _} = CardDraft.to_engine(d)
  end

  test "placing onto the other treasure swaps them", %{draft: d} do
    d = CardDraft.place(d, 1, 1, 3)
    assert d.rows == ["#####", "...2#", "#.#.#", "#1#..", "#.###"]
    assert {:ok, _} = CardDraft.to_engine(d)
  end

  test "set_kind only accepts known kinds", %{draft: d} do
    assert CardDraft.set_kind(d, 2, "owl").treasures == [:map, :owl]
    assert CardDraft.set_kind(d, 2, "sword") == d
  end
end
