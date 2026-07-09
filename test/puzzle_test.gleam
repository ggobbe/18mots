import dixhuit_mots/puzzle
import gleam/list
import gleeunit/should

pub fn puzzle_test() {
  let assert Ok(bank) = puzzle.parse_word_bank(test_word_bank())
  let assert Ok(first) = puzzle.generate(bank, "2026-07-09", "2026-07-09")
  let assert Ok(second) = puzzle.generate(bank, "2026-07-09", "2026-07-09")

  should.equal(first, second)
  should.equal(18, list.length(first))
  should.equal(
    [4, 4, 4, 5, 5, 5, 6, 6, 6, 7, 7, 7, 8, 8, 8, 9, 9, 9],
    round_lengths(first),
  )
}

pub fn available_date_test() {
  should.equal(True, puzzle.is_available_date("2026-07-09", "2026-07-09"))
  should.equal(False, puzzle.is_available_date("2026-07-08", "2026-07-09"))
  should.equal(False, puzzle.is_available_date("2026-07-10", "2026-07-09"))
}

pub fn generator_rejects_future_date_test() {
  let assert Ok(bank) = puzzle.parse_word_bank(test_word_bank())
  let result = puzzle.generate(bank, "2026-07-10", "2026-07-09")

  should.equal(True, case result {
    Error(_) -> True
    Ok(_) -> False
  })
}

fn round_lengths(rounds: List(puzzle.Round)) -> List(Int) {
  case rounds {
    [] -> []
    [round, ..rest] -> [puzzle.tile_count(round), ..round_lengths(rest)]
  }
}

fn test_word_bank() -> String {
  "pour\nnous\nelle\ntout\nplus\nquoi\nêtre\nveux\npeux\navait\ncomme\ncette\nquand\nalors\nchose\naussi\njamais\naccord\nparler\ndepuis\ndésolé\nchoses\ncomment\nquelque\nbonjour\nvoulais\nregarde\nattends\nfamille\npourquoi\nvraiment\ntoujours\npersonne\nbeaucoup\nmonsieur\ncomprends\nseulement\nlongtemps\ntellement\nconfiance\ntéléphone\n"
}
