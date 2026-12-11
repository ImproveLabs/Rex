#include <expo-modules-v2/views/StagedViewProps.h>

#include <algorithm>
#include <mutex>
#include <vector>

namespace expo::modules::v2::views {
  namespace {
    /** Handles whose owners are gone, waiting for the next commit to take them to Kotlin. */
    struct ReleaseQueue {
      std::mutex mutex;
      std::vector<int64_t> handles;

      void pushHandle(const int64_t handle) {
        std::lock_guard lock(mutex);
        handles.push_back(handle);
      }

      size_t drain(kolibri::binary::BinaryBuffer& out, const size_t max) {
        std::lock_guard lock(mutex);
        const size_t count = std::min(max, handles.size());
        if (count == 0) {
          return 0;
        }
        // The newest handles: the oldest wait for the next commit, which drains the rest.
        const auto first = handles.end() - static_cast<std::ptrdiff_t>(count);
        out.writeBytes(&*first, count * sizeof(int64_t));
        handles.erase(first, handles.end());
        return count;
      }
    };

    // Allocated once and never deleted, so its destructor never runs. A function-local `static
    // ReleaseQueue` would be destroyed at process exit, while Fabric can still free props, and so call
    // `~StagedViewProps`, on its own threads. Those calls would then lock a destroyed mutex.
    ReleaseQueue& releaseQueue() {
      NO_DESTROY static auto* instance = new ReleaseQueue();
      return *instance;
    }
  } // namespace

  StagedViewProps::Shared StagedViewProps::adopt(const int64_t handle) {
    return std::make_shared<const StagedViewProps>(handle);
  }

  StagedViewProps::~StagedViewProps() {
    releaseQueue()
      .pushHandle(handle_);
  }

  size_t StagedViewProps::drainReleased(kolibri::binary::BinaryBuffer& out, const size_t max) {
    return releaseQueue()
      .drain(out, max);
  }
} // namespace expo::modules::v2::views
