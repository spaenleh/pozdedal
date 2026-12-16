defmodule Pozdedal.CatalogTest do
  use Pozdedal.DataCase, async: true

  alias Pozdedal.Catalog
  alias Pozdedal.Engine.CardSetFile

  setup do
    {:ok, set} = Catalog.import_file(CardSetFile.original_path())
    %{set: Ash.load!(set, :cards)}
  end

  test "importing the original file stores its 50 cards in order", %{set: set} do
    assert set.name == "Original"
    assert length(set.cards) == 50
    assert hd(set.cards).code == "o01"
    assert hd(set.cards).treasures == [:map, :dagger]
  end

  test "exporting gives back the file", %{set: set} do
    assert Catalog.export(set) == File.read!(CardSetFile.original_path())
  end

  test "set names are unique" do
    assert {:error, _} = Catalog.import_file(CardSetFile.original_path())
  end

  test "a card update must stay a playable card", %{set: set} do
    card = hd(set.cards)

    assert {:error, _} = Catalog.update_card(card, %{rows: ["#####", "#####"]})
    assert {:error, _} = Catalog.update_card(card, %{treasures: [:map, :sword]})

    rows = ["#.###", "...1#", "#.#.#", "#2#..", "#.###"]
    assert {:ok, updated} = Catalog.update_card(card, %{rows: rows})
    assert updated.rows == rows
    assert Catalog.export(set) =~ ~s("rows": ["#.###", "...1#")
  end
end
