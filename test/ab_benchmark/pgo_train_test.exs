defmodule Mix.Tasks.Pgo.TrainTest do
  use ExUnit.Case, async: true

  alias ExVrp.ABBenchmark.Corpus
  alias ExVrp.ABBenchmark.Speed
  alias ExVrp.EU561Corpus
  alias ExVrp.EU561Corpus.Fleet
  alias Mix.Tasks.Pgo.Train

  test "every training instance is in the benchmark corpus or is an EU 561 week" do
    eu561_ids = for size <- EU561Corpus.sizes(), mode <- Fleet.rule_modes(), do: "eu561_#{size}_#{mode}"
    corpus_ids = MapSet.new(Enum.map(Corpus.entries(), & &1.id) ++ eu561_ids)
    assert Enum.all?(Train.training(), fn {id, _iterations} -> MapSet.member?(corpus_ids, id) end)
  end

  test "the training set leaves out the speed corpus's corpus instances, but for the one prize-collecting stand-in" do
    measured = MapSet.new(Speed.corpus(), fn {id, _iterations} -> id end)

    shared =
      for {id, _iterations} <- Train.training(),
          not String.starts_with?(id, "eu561_"),
          MapSet.member?(measured, id),
          do: id

    assert shared == ["pc_R1_10_4"]
  end
end
