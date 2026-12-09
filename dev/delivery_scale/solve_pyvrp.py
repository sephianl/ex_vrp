"""Solves one SolverForge delivery-scale instance with PyVRP, as solverforge-bench's own
adapter does (huge-scale/delivery-scale/src/delivery_scale_bench/solver/pyvrp.py), and
writes the routes as JSON. See README.md.

usage: python -I solve_pyvrp.py <instance.json.gz> <budget_s> <seed> <out.json>
"""

import gzip
import json
import sys
import time
from importlib.metadata import version

import numpy as np
import pyvrp


def travel_matrix(document):
    """floor(euclidean metres / 10 m/s + 0.5), the validator's rule, in row blocks."""
    points = [document["depot"], *document["deliveries"]]
    xs = np.array([p["x"] for p in points], dtype=np.int64)
    ys = np.array([p["y"] for p in points], dtype=np.int64)
    matrix = np.empty((len(xs), len(xs)), dtype=np.int64)
    for start in range(0, len(xs), 512):
        stop = min(start + 512, len(xs))
        dx = xs[start:stop, None] - xs[None, :]
        dy = ys[start:stop, None] - ys[None, :]
        metres = np.sqrt((dx * dx + dy * dy).astype(np.float64))
        matrix[start:stop] = np.floor(metres / 10.0 + 0.5).astype(np.int64)
    return xs, ys, matrix


def problem_data(document):
    xs, ys, matrix = travel_matrix(document)
    departure = document["departure_time"]
    return pyvrp.ProblemData(
        locations=[pyvrp.Location(float(x), float(y)) for x, y in zip(xs, ys)],
        clients=[
            pyvrp.Client(
                location=index + 1,
                delivery=[delivery["demand"]],
                service_duration=delivery["service"],
                tw_early=delivery["min_start"],
                tw_late=delivery["max_end"] - delivery["service"],
            )
            for index, delivery in enumerate(document["deliveries"])
        ],
        depots=[pyvrp.Depot(location=0)],
        vehicle_types=[
            pyvrp.VehicleType(
                num_available=document["vehicle_count"],
                capacity=[document["capacity"]],
                tw_early=departure,
                start_late=departure,
            )
        ],
        distance_matrices=[matrix],
        duration_matrices=[matrix],
    )


def main(instance_path, budget_s, seed, out_path):
    document = json.load(gzip.open(instance_path))
    data = problem_data(document)

    started = time.monotonic()
    result = pyvrp.solve(data, stop=pyvrp.stop.MaxRuntime(budget_s), seed=seed, display=True)
    wall_ms = int((time.monotonic() - started) * 1000)

    best = result.best
    ids = [delivery["id"] for delivery in document["deliveries"]]
    summary = {
        "solver": f"PyVRP {version('pyvrp')}",
        "variant": "pyvrp",
        "instance": document["name"],
        "seed": seed,
        "budget_s": budget_s,
        "wall_ms": wall_ms,
        "iterations": result.num_iterations,
        "feasible": best.is_feasible(),
        "distance": int(best.distance()),
        "num_routes": best.num_routes(),
    }
    print(summary)
    routes = [[ids[activity.idx] for activity in route if activity.is_client()] for route in best.routes()]
    json.dump({**summary, "routes": routes}, open(out_path, "w"))


if __name__ == "__main__":
    main(sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4])
