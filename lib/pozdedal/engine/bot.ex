defmodule Pozdedal.Engine.Bot do
  @moduledoc """
  A greedy computer player. While laying, it tries every card of its hand at
  every legal spot and rotation and keeps a lay that allows the largest
  harvest (ties broken at random); it then always claims that harvest.
  It passes only when no card fits.
  """

  alias Pozdedal.Engine.{Board, Game, HarvestSearch}

  @doc """
  The move the bot plays for `player`, who must be the current player.
  `rng` is a `:rand` state for tie-breaking; pass `nil` to seed one.
  """
  @spec choose(Game.t(), Game.player(), :rand.state() | nil) :: Game.move()
  def choose(game, player, rng \\ nil)

  def choose(%Game{phase: :harvest} = game, _player, _rng) do
    case HarvestSearch.best(game.board, game.laid_pos) do
      [] -> :end_turn
      targets -> {:harvest, targets}
    end
  end

  def choose(%Game{phase: :lay} = game, player, rng) do
    options =
      for card <- game.hands[player],
          {pos, rotation} <- Board.legal_placements(game.board, card) do
        {:ok, board} = Board.place(game.board, pos, card, rotation)
        {length(HarvestSearch.best(board, pos)), {:lay, card.id, pos, rotation}}
      end

    case options do
      [] ->
        :pass

      _ ->
        best = options |> Enum.map(&elem(&1, 0)) |> Enum.max()
        top = for {^best, move} <- options, do: move
        {index, _rng} = :rand.uniform_s(length(top), rng || :rand.seed_s(:exsss))
        Enum.at(top, index - 1)
    end
  end
end
