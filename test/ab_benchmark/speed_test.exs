defmodule ExVrp.ABBenchmark.SpeedTest do
  use ExUnit.Case, async: true

  alias ExVrp.ABBenchmark.Corpus
  alias ExVrp.ABBenchmark.Speed
  alias ExVrp.EU561Corpus
  alias ExVrp.EU561Corpus.Fleet

  test "every speed corpus instance is in the benchmark corpus or is an EU 561 week" do
    eu561_ids = for size <- EU561Corpus.sizes(), mode <- Fleet.rule_modes(), do: "eu561_#{size}_#{mode}"
    corpus_ids = MapSet.new(Enum.map(Corpus.entries(), & &1.id) ++ eu561_ids)
    assert Enum.all?(Speed.corpus(), fn {id, _iterations} -> MapSet.member?(corpus_ids, id) end)
  end

  test "the speed corpus measures the tiny and medium EU 561 weeks in every rule mode, never the full one" do
    ids = Enum.map(Speed.corpus(), fn {id, _iterations} -> id end)

    for size <- [:tiny, :medium], mode <- Fleet.rule_modes() do
      assert "eu561_#{size}_#{mode}" in ids
    end

    refute Enum.any?(ids, &String.starts_with?(&1, "eu561_full"))
  end

  test "reads the instruction count from Callgrind's totals line" do
    callgrind_out = "version: 1\ncreator: callgrind-3.27.1\nevents: Ir\nsummary: 908441628\ntotals: 908441628\n"
    assert Speed.event_counts_from_callgrind_out(callgrind_out) == %{"Ir" => 908_441_628}
  end

  test "reads every simulated event from the totals line, in the events line's order" do
    callgrind_out =
      "events: Ir Dr Dw I1mr D1mr D1mw ILmr DLmr DLmw Bc Bcm Bi Bim\n" <>
        "summary: 1000 300 200 1 2 3 4 5 6 70 8 9 10\ntotals: 1000 300 200 1 2 3 4 5 6 70 8 9 10\n"

    assert %{"Ir" => 1000, "D1mw" => 3, "Bcm" => 8, "Bim" => 10} = Speed.event_counts_from_callgrind_out(callgrind_out)
  end

  test "a process Callgrind traced but never counted in contributes nothing" do
    assert Speed.event_counts_from_callgrind_out("version: 1\nevents: Ir\n") == %{}
  end

  test "estimated cycles add each miss's penalty to the instructions" do
    counts = %{"Ir" => 1000, "I1mr" => 1, "D1mr" => 2, "D1mw" => 3, "ILmr" => 4, "DLmr" => 5, "DLmw" => 6}
    branches = %{"Bc" => 70, "Bcm" => 8, "Bi" => 9, "Bim" => 10}
    assert Speed.estimated_cycles(Map.merge(counts, branches)) == 1000 + 10 * 6 + 100 * 15 + 15 * 18
  end

  test "without the simulation the cycle estimate is the instruction count" do
    assert Speed.estimated_cycles(%{"Ir" => 1234}) == 1234
  end

  test "reads the final distance from the solve's output, past the solver's logging" do
    output = "make: Nothing to be done for 'all'.\nBENCH_SPEED distance=4711\n"
    assert Speed.distance_from_solve_output(output) == {:ok, 4711}
  end

  test "a solve that printed no distance is an error" do
    assert {:error, _reason} = Speed.distance_from_solve_output("** (MatchError) no match\n")
  end
end
