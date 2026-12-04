function [ok, detail] = weifr_reference_compare(cur, base)
%% probe_reprojection_reference E6R5-E6R8: this run's record against the WEIFR oracle
% Collin Snitchler
% 02.12.2026
% cur: the run's record (probe_reprojection_reference builds it; the same
% fields make_weifr_reprojection_oracle stores as the baseline); base: the
% oracle's baseline (weifr_reference_baseline). ok: 1 x 4 logical, E6R5 to
% E6R8; detail: 1 x 4 cell of plain text.
% E6R5 the run assigns faces, with the oracle's face, assigned and
%      legacy-zero counts
% E6R6 the ordered vertex, face, value (double and float32), view and mask
%      arrays hash as the oracle's
% E6R7 the phase-1 projected_output is valid, matches the oracle's fields
%      and counts, and keeps assigned faces apart from the unassigned
%      (canonical NaN) faces, which are the legacy zeros
% E6R8 the .cdf payload after its 8 header lines and the .ply bytes hash as
%      the oracle's
ok = false(1, 4);
detail = cell(1, 4);
ok(1) = cur.face_count == base.face_count && cur.assigned_count == base.assigned_count && ...
    cur.mask_count > 0 && cur.legacy_zero_count == base.legacy_zero_count;
detail{1} = sprintf('faces=%d assigned=%d legacy_zero=%d (oracle %d/%d/%d)', cur.face_count, ...
    cur.mask_count, cur.legacy_zero_count, base.face_count, base.assigned_count, base.legacy_zero_count);
arrays = {'vertex_array_sha256', 'face_array_sha256', 'data_proj_double_sha256', ...
    'data_proj_float32_sha256', 'viewi_sha256', 'assignment_mask_sha256'};
same = cellfun(@(f) strcmp(cur.(f), base.(f)), arrays);
ok(2) = all(same);
differ = strjoin(arrays(~same), ', ');
if isempty(differ), differ = 'none'; end
detail{2} = sprintf('little-endian canonical array hashes; differ: %s', differ);
po = {'status', 'face_order', 'face_indexing', 'validity', 'output_sha256', 'target_mesh_digest', ...
    'projection_contract_digest'};
ok(3) = cur.po_ok && cur.po_err_empty && ...
    all(cellfun(@(f) strcmp(cur.projected_output.(f), base.projected_output.(f)), po)) && ...
    cur.projected_assigned_count == base.projected_assigned_count && ...
    cur.projected_unassigned_count == base.projected_unassigned_count && ...
    cur.projected_assigned_count == cur.mask_count && cur.projected_unassigned_count > 0 && ...
    cur.legacy_zero_count == cur.projected_unassigned_count;
detail{3} = sprintf('finite=%d canonical-NaN=%d legacy-zero=%d', cur.projected_assigned_count, ...
    cur.projected_unassigned_count, cur.legacy_zero_count);
ok(4) = cur.cdf_header_ok && strcmp(cur.cdf_payload_sha256, base.cdf_payload_sha256) && cur.ply_ok && ...
    cur.output_ply_bytes == base.output_ply_bytes && strcmp(cur.output_ply_sha256, base.output_ply_sha256);
detail{4} = sprintf('cdf=%s ply=%s (oracle cdf=%s ply=%s)', cur.cdf_payload_sha256, cur.output_ply_sha256, ...
    base.cdf_payload_sha256, base.output_ply_sha256);
end
