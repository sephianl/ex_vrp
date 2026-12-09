"""Checks solve results against solverforge-bench's delivery-scale rules
(huge-scale/delivery-scale/src/delivery_scale_bench/validation.py) and recomputes their
total travel time, so no solver's self-reported cost is trusted. See README.md.

usage: python -I validate.py <instance.json.gz> <result.json>...
"""

import gzip
import json
import math
import sys


def travel(x1, y1, x2, y2):
    return math.floor(math.sqrt(float((x1 - x2) ** 2 + (y1 - y2) ** 2)) / 10.0 + 0.5)


def total_travel_or_violation(document, routes):
    if len(routes) > document["vehicle_count"]:
        return f"{len(routes)} routes for {document['vehicle_count']} vehicles"
    deliveries = {delivery["id"]: delivery for delivery in document["deliveries"]}
    depot_x, depot_y = document["depot"]["x"], document["depot"]["y"]
    seen = set()
    total = 0
    for route in filter(None, routes):
        load, clock, x, y = 0, document["departure_time"], depot_x, depot_y
        for delivery_id in route:
            delivery = deliveries.get(delivery_id)
            if delivery is None or delivery_id in seen:
                return f"unknown or repeated delivery {delivery_id}"
            seen.add(delivery_id)
            load += delivery["demand"]
            leg = travel(x, y, delivery["x"], delivery["y"])
            total += leg
            clock = max(clock + leg, delivery["min_start"]) + delivery["service"]
            if clock > delivery["max_end"]:
                return f"{delivery_id} ends at {clock}, after {delivery['max_end']}"
            x, y = delivery["x"], delivery["y"]
        if load > document["capacity"]:
            return f"a route carries {load} > {document['capacity']}"
        total += travel(x, y, depot_x, depot_y)
    if len(seen) < len(deliveries):
        return f"{len(deliveries) - len(seen)} deliveries unassigned"
    return total


def main(instance_path, result_paths):
    document = json.load(gzip.open(instance_path))
    print(f"{'variant':18} {'seed':>4} {'routes':>6} {'iterations':>10} {'validated travel':>16}")
    for path in result_paths:
        result = json.load(open(path))
        outcome = total_travel_or_violation(document, result["routes"])
        if isinstance(outcome, int) and outcome != result["distance"]:
            outcome = f"{outcome}, but the solver reported {result['distance']}"
        print(
            f"{result.get('variant', '?'):18} {result['seed']:>4} {len(result['routes']):>6} "
            f"{result['iterations']:>10} {outcome:>16}"
        )


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2:])
