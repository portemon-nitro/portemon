// G2D screen/cell/tiles/animation/palette/resdat operation arm declarations.
#pragma once

#include "runtime/src/producer/operation_support.hpp"

namespace portemon::runtime::producer::operation_detail {

bool valid_sha1_file_output(const Sha1FileOutput& output) noexcept;
bool valid_pixels_file_output(const PixelsFileOutput& output) noexcept;
bool valid_pixels_file_path(std::string_view path, const PixelsFileOutput& output) noexcept;
std::string pixels_file_path(const PixelsFileOutput& output, std::uint32_t width,
                             std::uint32_t height, std::span<const std::uint8_t> pixels);

[[nodiscard]] Result<Operation> decode_g2d_screen(const InputValue& sources,
                                                  const InputValue& parameters,
                                                  const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_g2d_tile_grid(const InputValue& sources,
                                                     const InputValue& parameters,
                                                     const InputValue& outputs);
[[nodiscard]] Result<Operation>
decode_g2d_cell(const InputValue& sources, const InputValue& parameters, const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_g2d_cell_bank(const InputValue& sources,
                                                     const InputValue& parameters,
                                                     const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_g2d_archive_scan(const InputValue& sources,
                                                        const InputValue& parameters,
                                                        const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_g2d_tiles(const InputValue& sources,
                                                 const InputValue& parameters,
                                                 const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_g2d_animation(const InputValue& sources,
                                                     const InputValue& parameters,
                                                     const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_g2d_column_frames(const InputValue& sources,
                                                         const InputValue& parameters,
                                                         const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_g2d_palette(const InputValue& sources,
                                                   const InputValue& parameters,
                                                   const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_g2d_picture_tracks(const InputValue& sources,
                                                          const InputValue& parameters,
                                                          const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_g2d_resdat_validate(const InputValue& sources,
                                                           const InputValue& parameters,
                                                           const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_g2d_animation_metadata(const InputValue& sources,
                                                              const InputValue& parameters,
                                                              const InputValue& outputs);
[[nodiscard]] Result<Operation> decode_g2d_resdat_frames(const InputValue& sources,
                                                         const InputValue& parameters,
                                                         const InputValue& outputs);

[[nodiscard]] Result<std::monostate> validate_g2d_screen_result(const G2dScreen& screen_operation,
                                                                const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g2d_cell_result(const G2dCellOperation& cell_operation, const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g2d_archive_scan_result(const G2dArchiveScanOperation& scan_operation,
                                 const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g2d_cell_bank_result(const G2dCellBankOperation& bank_operation,
                              const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g2d_tiles_result(const G2dTilesOperation& tiles_operation, const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g2d_column_frames_result(const G2dColumnFramesOperation& column_operation,
                                  const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g2d_animation_result(const G2dAnimationOperation& animation_operation,
                              const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g2d_animation_bank_result(const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g2d_palette_result(const G2dPaletteOperation& palette_operation,
                            const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g2d_animation_metadata_result(const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g2d_resdat_validate_result(const ResdatValidateOperation& resdat_operation,
                                    const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g2d_picture_tracks_result(const Operation& operation, const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g2d_resdat_frames_result(const G2dResdatFramesOperation& resdat_operation,
                                  const OperationResult& result);
[[nodiscard]] Result<std::monostate>
validate_g2d_archive_scan_result_paths(const OperationResult&,
                                       const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_g2d_cell_bank_result_paths(const OperationResult& result,
                                    const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_g2d_cell_result_paths(const OperationResult& result,
                               const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_g2d_tiles_result_paths(const OperationResult& result,
                                const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_g2d_animation_result_paths(const OperationResult& result,
                                    const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_g2d_palette_result_paths(const OperationResult&,
                                  const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_g2d_animation_metadata_result_paths(const OperationResult&,
                                             const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_g2d_resdat_frames_result_paths(const OperationResult& result,
                                        const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_g2d_animation_bank_result_paths(const OperationResult& result,
                                         const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_g2d_resdat_validate_result_paths(const OperationResult&,
                                          const std::vector<std::string>& output_paths);
[[nodiscard]] Result<std::monostate>
validate_g2d_screen_result_paths(const OperationResult& result,
                                 const std::vector<std::string>& output_paths);

[[nodiscard]] Result<PreparedArtifact> execute_g2d_cell(const G2dCellOperation& cell_operation,
                                                        OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_g2d_cell_bank(const G2dCellBankOperation& bank_operation,
                      OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_g2d_archive_scan(const G2dArchiveScanOperation& scan_operation,
                         OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact> execute_g2d_tiles(const G2dTilesOperation& tiles_operation,
                                                         OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_g2d_animation(const G2dAnimationOperation& animation_operation,
                      OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_g2d_column_frames(const G2dColumnFramesOperation& column_operation,
                          OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_g2d_animation_metadata(const G2dAnimationMetadataOperation& metadata_operation,
                               OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_g2d_resdat_frames(const G2dResdatFramesOperation& resdat_operation,
                          OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_g2d_palette(const G2dPaletteOperation& palette_operation,
                    OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_g2d_picture_tracks(const PictureTracksOperation& picture_operation,
                           OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact>
execute_g2d_resdat_validate(const ResdatValidateOperation& resdat_operation,
                            OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact> execute_g2d_tile_grid(const G2dTileGrid& tile_grid,
                                                             OperationExecutionContext context);
[[nodiscard]] Result<PreparedArtifact> execute_g2d_screen(const G2dScreen& screen,
                                                          OperationExecutionContext context);

[[nodiscard]] bool valid_g2d_animation_configuration(const G2dAnimationOperation& configuration);
[[nodiscard]] bool
valid_g2d_column_frames_configuration(const G2dColumnFramesOperation& configuration);
[[nodiscard]] bool valid_g2d_palette_configuration(const G2dPaletteOperation& configuration);
[[nodiscard]] bool
valid_g2d_animation_metadata_configuration(const G2dAnimationMetadataOperation& configuration);
[[nodiscard]] bool
valid_g2d_resdat_frames_configuration(const G2dResdatFramesOperation& configuration);
[[nodiscard]] bool
valid_g2d_picture_tracks_configuration(const PictureTracksOperation& configuration);
[[nodiscard]] bool
valid_g2d_resdat_validate_configuration(const ResdatValidateOperation& configuration);
[[nodiscard]] bool valid_g2d_screen_configuration(const G2dScreen& configuration);
[[nodiscard]] bool valid_g2d_cell_configuration(const G2dCellOperation& configuration);
[[nodiscard]] bool valid_g2d_cell_bank_configuration(const G2dCellBankOperation& configuration);
[[nodiscard]] bool
valid_g2d_archive_scan_configuration(const G2dArchiveScanOperation& configuration);
[[nodiscard]] bool valid_g2d_tiles_configuration(const G2dTilesOperation& configuration);
[[nodiscard]] bool valid_g2d_tile_grid_configuration(const G2dTileGrid& configuration);
void hash_g2d_screen_configuration(codec::Sha256& producer_context, const G2dScreen& configuration);
void hash_g2d_tile_grid_configuration(codec::Sha256& producer_context,
                                      const G2dTileGrid& configuration);
void hash_g2d_cell_configuration(codec::Sha256& producer_context,
                                 const G2dCellOperation& configuration);
void hash_g2d_cell_bank_configuration(codec::Sha256& producer_context,
                                      const G2dCellBankOperation& configuration);
void hash_g2d_archive_scan_configuration(codec::Sha256& producer_context,
                                         const G2dArchiveScanOperation& configuration);
void hash_g2d_tiles_configuration(codec::Sha256& producer_context,
                                  const G2dTilesOperation& configuration);
void hash_g2d_column_frames_configuration(codec::Sha256& producer_context,
                                          const G2dColumnFramesOperation& configuration);
void hash_g2d_animation_configuration(codec::Sha256& producer_context,
                                      const G2dAnimationOperation& configuration);
void hash_g2d_resdat_frames_configuration(codec::Sha256& producer_context,
                                          const G2dResdatFramesOperation& configuration);
void hash_g2d_palette_configuration(codec::Sha256& producer_context,
                                    const G2dPaletteOperation& configuration);
void hash_g2d_animation_metadata_configuration(codec::Sha256& producer_context,
                                               const G2dAnimationMetadataOperation& configuration);
void hash_g2d_picture_tracks_configuration(codec::Sha256& producer_context,
                                           const PictureTracksOperation& configuration);
void hash_g2d_resdat_validate_configuration(codec::Sha256& producer_context,
                                            const ResdatValidateOperation& configuration);

} // namespace portemon::runtime::producer::operation_detail
