#ifndef EX_VRP_DUTYLIMITS_H
#define EX_VRP_DUTYLIMITS_H

#include "Measure.h"

#include <cstddef>

namespace ex_vrp
{
/**
 * What bounds one duty period, the time between two rests (see
 * DutySegment), and what the route's first and last periods carry in from
 * outside it. A limit of max() bounds nothing.
 *
 * Up to ``maxReducedRests`` periods of a route that end at a rest may run to
 * ``reducedDuty`` instead of ``duty``: those before a reduced daily rest
 * (EU 561/2006 art. 8(4)). The route's last period ends at its end depot, not
 * at a rest, so it never does.
 *
 * Up to ``maxExtendedDrives`` periods of a route, its last one included, may
 * drive to ``extendedDrive`` instead of ``drive``: the extended daily driving
 * times of EU 561/2006 art. 6(1). A period may take both allowances.
 */
struct DutyLimits
{
    // The most reduced rests a route can take: art. 8(4) allows three
    // between two weekly rests. DutySegment keeps this many savings.
    static constexpr size_t MAX_REDUCED_RESTS = 3;

    // The most extended drives a route can take: art. 6(1) allows two a
    // week. DutySegment keeps this many savings.
    static constexpr size_t MAX_EXTENDED_DRIVES = 2;

    Duration duty;                   // Elapsed time, waiting included
    Duration drive;                  // Travel only
    Duration dutyCarryIn;            // Duty before the route, in its first
    Duration driveCarryIn;           // Driving before the route, in its first
    Duration dutyAfterEnd;           // Duty after the route, in its last
    Duration reducedDuty = duty;     // Duty before a reduced rest, >= duty
    size_t maxReducedRests = 0;      // Periods that may run to reducedDuty
    Duration extendedDrive = drive;  // Driving of an extended period, >= drive
    size_t maxExtendedDrives = 0;    // Periods that may drive extendedDrive
};
}  // namespace ex_vrp

#endif  // EX_VRP_DUTYLIMITS_H
