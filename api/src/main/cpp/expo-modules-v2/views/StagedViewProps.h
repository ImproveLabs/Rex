#pragma once

#include <memory>

#include <kolibri/binary/BinaryBuffer.h>

namespace expo::modules::v2::views {
  class StagedViewProps final {
  public:
    using Shared = std::shared_ptr<const StagedViewProps>;

    /** Takes ownership of the stage entry [handle]. */
    static Shared adopt(int64_t handle);

    /**
     * Moves up to [max] handles queued for release into [out], each an `i64`. Returns how many it
     * wrote. Safe on any thread.
     */
    static size_t drainReleased(kolibri::binary::BinaryBuffer& out, size_t max);

    explicit StagedViewProps(int64_t handle) : handle_(handle) {
    }

    ~StagedViewProps();

    StagedViewProps(const StagedViewProps&) = delete;

    StagedViewProps& operator=(const StagedViewProps&) = delete;

    [[nodiscard]] int64_t handle() const { return handle_; }

  private:
    const int64_t handle_;
  };
} // namespace expo::modules::v2::views
