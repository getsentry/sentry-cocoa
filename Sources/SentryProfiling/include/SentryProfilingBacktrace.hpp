#pragma once

#ifdef __cplusplus

#    include <cstdint>
#    include <string>
#    include <vector>

namespace sentry {
namespace profiling {

    struct ThreadMetadata {
        std::uint64_t threadID;
        std::string name;
        int priority;
    };

    struct Backtrace {
        ThreadMetadata threadMetadata;
        std::uint64_t absoluteTimestamp;
        std::vector<std::uintptr_t> addresses;
    };

} // namespace profiling
} // namespace sentry

#endif // __cplusplus
