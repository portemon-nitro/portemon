// Suite entry points registered by the native test runner.
#pragma once

namespace portemon::runtime::tests {

void buffer_tests();
void host_tests();
void value_tests();
void codec_tests();
void nitro_g3d_tests();
void nitro_spl_tests();
void nitro_g2d_tests();
void rom_source_tests();
void producer_session_tests();
void producer_operation_battle_tests();
void producer_operation_bundle_tests();
void producer_operation_model_tests();
void producer_operation_mon_tests();
void producer_operation_raster_g2d_tests();
void producer_operation_script_tests();
void producer_operation_field_tests();
void producer_operation_audio_tests();
void producer_operation_misc_tests();
void g2d_palette_bank_tests();
void audio_sbnk_tests();
void mon_catalog_tests();
void producer_scheduler_tests();
void storage_store_tests();
void storage_snapshot_tests();
void storage_blob_tests();

} // namespace portemon::runtime::tests
