import dixhuit_mots/game
import dixhuit_mots/puzzle.{Round, Tile}
import dixhuit_mots/storage.{ActiveAttempt}
import gleam/option.{None, Some}

pub fn stale_timer_is_ignored_test() {
  let #(model, _) = game.init("2026-07-01", [round()], None, False, 10)
  let #(model, _) = game.update(model, game.TimerTicked(9))

  assert game.timer_token(model) == 10
  assert game.completion(model) == None
}

pub fn timeout_completes_game_test() {
  let attempt =
    ActiveAttempt(
      date: "2026-07-01",
      round_index: 0,
      seconds_left: 1,
      points: 0,
      remaining_lives: 6,
      shuffle_count: 0,
      easy_mode: False,
    )
  let #(model, _) = game.init("2026-07-01", [round()], Some(attempt), False, 10)
  let #(model, _) = game.update(model, game.TimerTicked(10))

  assert game.completion(model)
    == Some(game.Completion(
      score: 0,
      points: 0,
      failed_target: Some("test"),
      easy_mode: False,
    ))
}

fn round() -> puzzle.Round {
  Round(number: 1, target: "test", tiles: [
    Tile(id: 0, letter: "t"),
    Tile(id: 1, letter: "e"),
    Tile(id: 2, letter: "s"),
    Tile(id: 3, letter: "t"),
  ])
}
