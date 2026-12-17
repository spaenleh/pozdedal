defmodule Pozdedal.SettingsTest do
  use ExUnit.Case, async: true

  alias Pozdedal.Settings

  test "parses form params and falls back to defaults on bad values" do
    assert Settings.parse(nil) == %Settings{}

    assert %Settings{hand_size: 3, mode: :hard, deck: :generated, card_count: 70} =
             Settings.parse(%{
               "hand_size" => "3",
               "mode" => "hard",
               "deck" => "generated",
               "card_count" => "70"
             })

    assert Settings.parse(%{"hand_size" => "9", "mode" => "nope", "kinds" => "x"}) ==
             %Settings{}
  end

  test "round-trips through the stored map" do
    s = %Settings{
      hand_size: 1,
      mode: :easy,
      deck: :generated,
      treasures: 3,
      kinds: 8,
      bot_level: :expert
    }

    assert s |> Settings.to_map() |> Settings.parse() == s
    assert Settings.to_map(s)["mode"] == "easy"
  end

  test "game options and a summary" do
    assert Settings.game_opts(%Settings{hand_size: 4}) == [hand_size: 4, mode: :normal]
    assert Settings.describe(%Settings{}) == "hand of 2 · Normal"
    assert Settings.describe(%Settings{deck: :generated}) =~ "50 random cards"
  end
end
