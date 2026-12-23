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
    assert Speed.instructions_from_callgrind_out(callgrind_out) == 908_441_628
  end

  test "a process Callgrind traced but never counted in contributes nothing" do
    assert Speed.instructions_from_callgrind_out("version: 1\nevents: Ir\n") == 0
  end

  test "reads the final distance from the solve's output, past the solver's logging" do
    output = "make: Nothing to be done for 'all'.\nBENCH_SPEED distance=4711\n"
    assert Speed.distance_from_solve_output(output) == {:ok, 4711}
  end

  test "a solve that printed no distance is an error" do
    assert {:error, _reason} = Speed.distance_from_solve_output("** (MatchError) no match\n")
  end
end
