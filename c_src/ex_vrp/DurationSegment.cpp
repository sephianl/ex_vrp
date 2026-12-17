#include "DurationSegment.h"

#include <fstream>

using ex_vrp::Duration;
using ex_vrp::DurationSegment;

Duration DurationSegment::prevEndLate() const { return prevEndLate_; }

Duration DurationSegment::releaseTime() const { return releaseTime_; }

Duration DurationSegment::slack() const
{
    // We have wait duration if release time is after the end of the previous
    // trip. Starting any later only increases that wait duration, so there
    // is then definitely no slack.
    auto const prevSlack = std::max<Duration>(prevEndLate_ - releaseTime_, 0);
    return std::min(startLate() - startEarly(), prevSlack);
}

DurationSegment::DurationSegment(ProblemData::Client const &client)
    : duration_(client.serviceDuration),
      startEarly_(client.twEarly),
      startLate_(client.twLate),
      releaseTime_(client.releaseTime)
{
}

DurationSegment::DurationSegment(ProblemData::Depot const &depot)
    : startEarly_(depot.twEarly), startLate_(depot.twLate)
{
}

DurationSegment DurationSegment::reload(ProblemData::Depot const &depot)
{
    return {depot.serviceDuration, 0, depot.twEarly, depot.twLate, 0};
}

DurationSegment::DurationSegment(ProblemData::VehicleType const &vehicleType,
                                 Duration const twLate)
    : startEarly_(vehicleType.twEarly), startLate_(twLate)
{
}

std::ostream &operator<<(std::ostream &out, DurationSegment const &segment)
{
    // clang-format off
    return out << "duration=" << segment.duration() 
               << ", time_warp=" << segment.timeWarp()
               << ", start_early=" << segment.startEarly()
               << ", start_late=" << segment.startLate()
               << ", release_time=" << segment.releaseTime()
               << ", prev_end_late=" << segment.prevEndLate()
               << ", drive=" << segment.drive();
    // clang-format on
}
