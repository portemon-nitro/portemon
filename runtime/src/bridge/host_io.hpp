#pragma once

#include "runtime/src/producer/host.hpp"

#include <memory>

namespace love::filesystem {
class File;
class Filesystem;
} // namespace love::filesystem

namespace love::image {
class Image;
} // namespace love::image

namespace portemon::runtime::bridge {

[[nodiscard]] Result<std::shared_ptr<producer::HostIo>>
create_host_io(love::filesystem::Filesystem* filesystem, love::image::Image* image);

[[nodiscard]] std::shared_ptr<producer::DroppedFileCapability>
retain_dropped_file(love::filesystem::File* file);

} // namespace portemon::runtime::bridge
