extends RefCounted

## Phase 4E-A-3 copy-on-adopt ownership writer.
##
## The writer establishes ownership only:
##   O = original developer script (never modified)
##   B = exact byte copy of O under the managed root (adopted base)
##   G = generated FlowBlocks ownership script that extends B
##   target node attaches G
##
## Selected functions remain in B. Their bodies are not extracted, and
## existing super dispatch is not changed. Reports keep ownership established
## separate from lifecycle extraction completed.
##
## Path safety uses Godot's path-based filesystem API. Checks reject existing
## symlinks and are repeated around writes, but they cannot be made atomic with
## open or rename. A hostile process that changes a path component during the
## transaction can still redirect file operations. See adopted_base_store.gd.

const Identity = preload("res://addons/block_code/script_coexistence/generated_script_identity.gd")
const Planner = preload("res://addons/block_code/script_coexistence/script_inheritance_planner.gd")
const Preflight = preload("res://addons/block_code/script_adoption/script_adoption_preflight.gd")
const Store = preload("res://addons/block_code/script_adoption/adopted_base_store.gd")
const Generator = preload("res://addons/block_code/code_generation/script_generator.gd")
const Validator = preload("res://addons/block_code/script_coexistence/generated_script_validator.gd")
const CollisionChecker = preload("res://addons/block_code/script_coexistence/member_collision_checker.gd")
const Applier = preload("res://addons/block_code/script_coexistence/script_coexistence_applier.gd")
const ChangeDetector = preload("res://addons/block_code/script_sync/script_sync_change_detector.gd")
const AdoptionProvenance = preload("res://addons/block_code/script_adoption/adoption_provenance.gd")
const PreservedCodeRegion = preload("res://addons/block_code/script_sync/preserved_code_region.gd")

const ERROR_MISSING_TARGET := "missing_target"
const ERROR_MISSING_BLOCK_SCRIPT := "missing_block_script"
const ERROR_SELECTION_NOT_CONFIRMED := "selection_not_confirmed"
const ERROR_NO_SELECTION := "no_selection"
const ERROR_STALE_PREFLIGHT := "stale_preflight"
const ERROR_SOURCE_CHANGED := "source_changed"
const ERROR_PREFLIGHT_BLOCKED := "preflight_blocked"
const ERROR_BLOCKED_FEATURE := "blocked_feature"
const ERROR_INVALID_ACKNOWLEDGEMENT := "invalid_acknowledgement"
const ERROR_ACKNOWLEDGEMENT_REQUIRED := "acknowledgement_required"
const ERROR_REVIEW_ACKNOWLEDGEMENT_REQUIRED := "review_acknowledgement_required"
const ERROR_INVALID_REVIEW_ACKNOWLEDGEMENT := "invalid_review_acknowledgement"
const ERROR_ALREADY_ADOPTED := "already_adopted"
const ERROR_EXISTING_GENERATED := "existing_generated"
const ERROR_INHERITANCE_PLAN_FAILED := "inheritance_plan_failed"
const ERROR_UNSUPPORTED_CHAIN := "unsupported_inheritance_chain"
const ERROR_IDENTITY_MISMATCH := "identity_mismatch"
const ERROR_PATH_COLLISION := "path_collision"
const ERROR_UNSAFE_MANAGED_PATH := "unsafe_managed_path"
const ERROR_INVALID_SOURCE_ENCODING := "invalid_source_encoding"
const ERROR_SOURCE_PARSE_FAILED := "source_parse_failed"
const ERROR_GENERATION_FAILED := "generation_failed"
const ERROR_HEADER_INVALID := "invalid_generated_header"
const ERROR_BASE_LOAD_FAILED := "base_load_failed"
const ERROR_GENERATED_LOAD_FAILED := "generated_load_failed"
const ERROR_COLLISION_FAILED := "collision_failed"
const ERROR_VALIDATION_FAILED := "validation_failed"
const ERROR_ATTACH_FAILED := "attach_failed"
const ERROR_BASELINE_FAILED := "baseline_failed"
const ERROR_FINAL_VERIFICATION_FAILED := "final_verification_failed"
const ERROR_INJECTED_FAILURE := "injected_failure"

const STAGE_PREPARED := "prepared"
const STAGE_BEFORE_ADOPTED_BASE_WRITE := "before_adopted_base_write"
const STAGE_AFTER_ADOPTED_BASE_WRITE := "after_adopted_base_write"
const STAGE_AFTER_GENERATED_WRITE := "after_generated_write"
const STAGE_AFTER_VALIDATION := "after_validation"
const STAGE_AFTER_ATTACH := "after_attach"
const STAGE_AFTER_METADATA := "after_metadata"


## Returns a complete, read-only ownership plan. This re-runs preflight and
## never writes files, changes scripts, or modifies serialization.
static func prepare(
	block_code_node,
	selection_report = null,
	scene_path: String = "",
	options: Dictionary = {},
) -> Dictionary:
	var managed_root := str(options.get("managed_root", Identity.GENERATED_ROOT))
	var result := _base_result(managed_root)
	result["ownership_established"] = false
	result["lifecycle_extraction_completed"] = false
	result["ownership_state"] = AdoptionProvenance.STATE_OWNERSHIP_READY
	result["ownership_message"] = "Ownership is prepared only. No lifecycle functions are extracted."
	if block_code_node == null:
		return _fail_result(
			result,
			ERROR_MISSING_TARGET,
			"BlockCode node is missing."
		)
	var block_script = block_code_node.get("block_script")
	if block_script == null:
		return _fail_result(
			result,
			ERROR_MISSING_BLOCK_SCRIPT,
			"BlockScriptSerialization is missing."
		)
	result["block_script"] = block_script
	var target: Node = block_code_node.get_parent()
	if target == null:
		return _fail_result(
			result,
			ERROR_MISSING_TARGET,
			"BlockCode node has no target parent node."
		)
	result["target"] = target

	var report := _normalize_selection_report(selection_report)
	result["selection_report"] = report
	if report.is_empty():
		return _fail_result(
			result,
			ERROR_SELECTION_NOT_CONFIRMED,
			"A selection report is required before adoption can start."
		)
	if not bool(report.get("confirmed", false)):
		return _fail_result(
			result,
			ERROR_SELECTION_NOT_CONFIRMED,
			"Confirm the selection before adoption can start."
		)
	if not bool(report.get("ok", false)):
		return _fail_result(
			result,
			ERROR_STALE_PREFLIGHT,
			"The selection report is not valid. Re-run preflight before adoption."
		)
	var selected_names := _normalize_selected_names(report.get("selected_functions", []))
	if selected_names.is_empty():
		return _fail_result(
			result,
			ERROR_NO_SELECTION,
			"Select at least one eligible or reviewed function before adoption."
		)
	result["selected_functions"] = selected_names

	var report_script_path := str(report.get("original_script", "")).strip_edges().simplify_path()
	var report_sha256 := str(report.get("source_sha256", "")).strip_edges()
	if report_script_path.is_empty() or report_sha256.is_empty():
		return _fail_result(
			result,
			ERROR_STALE_PREFLIGHT,
			"The selection report has no original script path or exact byte hash. Re-run preflight before adoption."
		)

	if (
		block_script.has_method("has_external_generated_script")
		and bool(block_script.has_external_generated_script())
	):
		return _fail_result(
			result,
			ERROR_ALREADY_ADOPTED,
			"This BlockCode target already has generated script metadata. Resolve the existing chain before adoption."
		)
	var existing_provenance = block_script.get("adoption_provenance")
	if (
		existing_provenance != null
		and existing_provenance.has_method("is_empty")
		and not bool(existing_provenance.is_empty())
	):
		return _fail_result(
			result,
			ERROR_ALREADY_ADOPTED,
			"This BlockCode target already has adoption provenance."
		)

	var resolved_scene := scene_path
	if resolved_scene.strip_edges().is_empty():
		resolved_scene = str(report.get("scene_path", ""))
	var plane_plan: Dictionary = Planner.plan_for_node(target, block_script, resolved_scene)
	result["plan"] = plane_plan
	if not bool(plane_plan.get("ok", false)):
		var plan_errors: Array = plane_plan.get("errors", [])
		var plan_message := "The inheritance chain could not be planned."
		if not plan_errors.is_empty():
			plan_message = str(plan_errors[0])
		return _fail_result(result, ERROR_INHERITANCE_PLAN_FAILED, plan_message)
	if bool(plane_plan.get("legacy", false)):
		return _fail_result(
			result,
			ERROR_UNSUPPORTED_CHAIN,
			"Legacy block scripts must be migrated before adoption."
		)
	if bool(plane_plan.get("unsaved", false)) or str(plane_plan.get("source_id", "")).is_empty():
		return _fail_result(
			result,
			ERROR_INHERITANCE_PLAN_FAILED,
			"The scene must be saved before adoption can start."
		)
	if int(plane_plan.get("mode", -1)) != Planner.Mode.VISUAL_ON_TOP:
		return _fail_result(
			result,
			ERROR_UNSUPPORTED_CHAIN,
			"Adoption in Phase 4E-A-3 supports only a handwritten developer script on top of the target chain."
		)
	if bool(plane_plan.get("has_generated_in_chain", false)):
		return _fail_result(
			result,
			ERROR_EXISTING_GENERATED,
			"An existing generated script is already in the inheritance chain. Adoption will not reuse or overwrite it."
		)
	if bool(plane_plan.get("reuse_existing_generated", false)):
		return _fail_result(
			result,
			ERROR_EXISTING_GENERATED,
			"An existing generated script cannot be reused by adoption."
		)
	var target_script = target.get_script()
	if target_script == null or not (target_script is GDScript):
		return _fail_result(
			result,
			ERROR_INHERITANCE_PLAN_FAILED,
			"The target node must have a handwritten GDScript attached."
		)
	if Identity.is_generated_script(target_script):
		return _fail_result(result, ERROR_EXISTING_GENERATED, "The target already has a generated script attached.")
	if str(plane_plan.get("extends_target", "")) != str(plane_plan.get("user_script_path", "")):
		return _fail_result(
			result,
			ERROR_INHERITANCE_PLAN_FAILED,
			"The target inheritance plan does not resolve to a plain developer script."
		)
	var planned_scene := str(plane_plan.get("scene_path", "")).strip_edges().simplify_path()
	var plan_node_path := str(plane_plan.get("node_path", ""))
	if planned_scene.is_empty():
		return _fail_result(
			result,
			ERROR_INHERITANCE_PLAN_FAILED,
			"The scene path could not be resolved for adoption."
		)
	var planned_source_id := str(plane_plan.get("source_id", ""))

	var fresh_preflight: Dictionary = Preflight.analyze(block_code_node, planned_scene)
	result["preflight"] = fresh_preflight
	if not bool(fresh_preflight.get("ok", false)):
		return _fail_result(
			result,
			ERROR_PREFLIGHT_BLOCKED,
			"Fresh preflight failed: %s" % str(fresh_preflight.get("message", "Unknown preflight error."))
		)
	var blockers: Array = _as_array(fresh_preflight.get("blockers", []))
	if not blockers.is_empty():
		return _fail_result(
			result,
			ERROR_PREFLIGHT_BLOCKED,
			"Fresh preflight has blockers: %s" % _first_item_message(blockers)
		)
	var preflight_status := str(fresh_preflight.get("status", ""))
	if not (preflight_status in [Preflight.STATUS_READY, Preflight.STATUS_REVIEW_REQUIRED]):
		return _fail_result(
			result,
			ERROR_PREFLIGHT_BLOCKED,
			"Fresh preflight status does not permit adoption: %s" % preflight_status
		)
	var script_info = fresh_preflight.get("script", {})
	if not (script_info is Dictionary):
		return _fail_result(result, ERROR_PREFLIGHT_BLOCKED, "Fresh preflight has no script information.")
	var fresh_script_path := str(script_info.get("path", "")).strip_edges().simplify_path()
	if fresh_script_path.is_empty():
		return _fail_result(result, ERROR_STALE_PREFLIGHT, "The original script path is missing in fresh preflight.")
	if fresh_script_path != report_script_path:
		return _fail_result(
			result,
			ERROR_STALE_PREFLIGHT,
			"The original script path changed since selection. Re-run preflight before adoption."
		)
	if fresh_script_path != str(plane_plan.get("user_script_path", "")).strip_edges().simplify_path():
		return _fail_result(
			result,
			ERROR_STALE_PREFLIGHT,
			"The target node script no longer matches the selected original script. Re-run preflight."
		)
	if bool(script_info.get("tool", false)) or _has_tool_script_feature(fresh_preflight):
		return _fail_result(
			result,
			ERROR_BLOCKED_FEATURE,
			"Tool scripts (@tool) are not supported in Phase 4E-A-3. A future investigation covers editor-time execution."
		)
	if str(script_info.get("class_name", "")) != "":
		return _fail_result(
			result,
			ERROR_BLOCKED_FEATURE,
			"Scripts with class_name are blocked in Phase 4E-A-3 because a copied script cannot reuse a global class name."
		)
	if _has_feature_kind_or_code(fresh_preflight, "dynamic_resource_load", "dynamic_resource_path_requires_review"):
		return _fail_result(
			result,
			ERROR_BLOCKED_FEATURE,
			"Dynamic resource path usage is blocked in Phase 4E-A-3."
		)
	if _has_feature_kind_or_code(fresh_preflight, "script_path_sensitive_code", "script_path_sensitive_code"):
		return _fail_result(
			result,
			ERROR_BLOCKED_FEATURE,
			"Script path-sensitive code is blocked in Phase 4E-A-3."
		)

	var identity_paths: Dictionary = Identity.adoption_paths_for(
		planned_scene, plan_node_path, fresh_script_path, managed_root
	)
	result["identity"] = identity_paths
	if not bool(identity_paths.get("ok", false)):
		var identity_code := str(identity_paths.get("error_code", ""))
		var identity_error_code := ERROR_IDENTITY_MISMATCH
		if identity_code == "path_collision":
			identity_error_code = ERROR_PATH_COLLISION
		elif identity_code in [
			Identity.ERROR_SYMLINK_NOT_ALLOWED,
			Identity.ERROR_PATH_RESOLUTION_FAILED,
			Identity.ERROR_SYMLINK_CHECKS_UNSUPPORTED,
			Identity.ERROR_OUTSIDE_MANAGED_ROOT,
		]:
			identity_error_code = ERROR_UNSAFE_MANAGED_PATH
		return _fail_result(
			result,
			identity_error_code,
			str(identity_paths.get("error", "Managed paths could not be resolved."))
		)
	if str(identity_paths.get("source_id", "")) != planned_source_id:
		return _fail_result(
			result,
			ERROR_IDENTITY_MISMATCH,
			"Managed path identity does not match the inheritance plan source_id."
		)
	var generated_path := str(identity_paths.get("generated_path", ""))
	var adopted_base_path := str(identity_paths.get("adopted_base_path", ""))
	var source_id := str(identity_paths.get("source_id", ""))
	result["generated_path"] = generated_path
	result["adopted_base_path"] = adopted_base_path
	result["source_id"] = source_id
	result["original_script_path"] = fresh_script_path

	if _path_exists(generated_path) or _path_exists(adopted_base_path):
		return _fail_result(
			result,
			ERROR_PATH_COLLISION,
			"An adopted base or generated script already exists at the planned managed path."
		)

	var source_read := Store.read_bytes(fresh_script_path)
	if not bool(source_read.get("ok", false)):
		return _fail_result(
			result,
			ERROR_SOURCE_CHANGED,
			str(source_read.get("error", "The original script could not be read."))
		)
	var actual_sha256 := str(source_read.get("sha256", ""))
	result["original_sha256"] = actual_sha256
	if actual_sha256 != report_sha256:
		return _fail_result(
			result,
			ERROR_SOURCE_CHANGED,
			"The original script bytes changed since selection. Re-run preflight before adoption."
		)
	if str(script_info.get("source_sha256", "")) != actual_sha256:
		return _fail_result(
			result,
			ERROR_SOURCE_CHANGED,
			"Fresh preflight exact byte hash does not match the original script."
		)

	var encoding_result := Store.validate_utf8_bytes(source_read.bytes)
	result["has_bom"] = bool(encoding_result.get("has_bom", false))
	result["byte_count"] = int(source_read.get("byte_count", 0))
	if not bool(encoding_result.get("ok", false)):
		return _fail_result(
			result,
			ERROR_INVALID_SOURCE_ENCODING,
			str(encoding_result.get("error", "The original script is not valid UTF-8."))
		)
	var source_text := str(encoding_result.get("text", ""))
	var source_validation := Validator.validate_source(source_text, null)
	if not bool(source_validation.get("ok", false)):
		return _fail_result(
			result,
			ERROR_SOURCE_PARSE_FAILED,
			"The original script failed Godot GDScript parse validation: %s"
			% str(source_validation.get("error_text", "parse error"))
		)

	var acknowledgement_result := _validate_acknowledgements(
		fresh_preflight, report, options
	)
	result["acknowledged_review_items"] = acknowledgement_result.get("acknowledged", [])
	result["required_acknowledgements"] = acknowledgement_result.get("required", [])
	if not bool(acknowledgement_result.get("ok", false)):
		return _fail_result(
			result,
			str(acknowledgement_result.get("error_code", ERROR_ACKNOWLEDGEMENT_REQUIRED)),
			str(acknowledgement_result.get("error", "Required acknowledgements are not valid."))
		)

	var selection_validation := _validate_fresh_selection(fresh_preflight, report, selected_names)
	if not bool(selection_validation.get("ok", false)):
		return _fail_result(
			result,
			str(selection_validation.get("error_code", ERROR_STALE_PREFLIGHT)),
			str(selection_validation.get("error", "The selected functions are not valid for fresh preflight."))
		)

	var ast_list = block_script.generate_ast_list()
	var context = Applier.build_generation_context(target, block_script, plane_plan, ast_list)
	context.extends_target = adopted_base_path
	context.extends_target_is_path = true
	context.source_id = source_id
	var generation = Generator.generate_coexistence_script(ast_list, block_script, context)
	result["context"] = context
	result["generation"] = generation
	if generation.has_errors():
		var generation_errors: Array = generation.errors
		return _fail_result(
			result,
			ERROR_GENERATION_FAILED,
			_errors_message(generation_errors, "Generated ownership script could not be created.")
		)
	var generated_source := str(generation.source)
	var header := Identity.parse_header(generated_source)
	if (
		not bool(header.get("is_generated", false))
		or not bool(header.get("valid", false))
		or not bool(header.get("supported", false))
		or str(header.get("source_id", "")) != source_id
		or not bool(header.get("body_hash_matches", false))
		or not bool(header.get("header_hash_matches", false))
	):
		return _fail_result(
			result,
			ERROR_HEADER_INVALID,
			"The generated ownership script header is invalid or has the wrong source_id."
		)

	var managed_lists := _managed_method_lists(generation.declared_methods)
	var managed_methods: Array = managed_lists["methods"]
	var managed_hooks: Array = managed_lists["hooks"]
	var baselines = ChangeDetector.extract_baselines(
		generated_source, managed_methods, managed_hooks
	)
	var baseline_check := _verify_baselines(baselines, managed_methods, managed_hooks)
	if not bool(baseline_check.get("ok", false)):
		return _fail_result(
			result,
			ERROR_BASELINE_FAILED,
			str(baseline_check.get("error", "Initial managed-function baselines are invalid."))
		)
	result["generated_source"] = generated_source
	result["generated_body_hash"] = str(header.get("body_hash", ""))
	result["generated_sha256"] = Identity.compute_bytes_sha256(generated_source.to_utf8_buffer())
	result["managed_functions"] = managed_methods
	result["managed_hooks"] = managed_hooks
	result["baselines"] = baselines
	result["adopted_base_sha256"] = actual_sha256
	result["provenance_state"] = AdoptionProvenance.STATE_OWNERSHIP_READY
	result["ok"] = true
	result["prepared"] = true
	result["message"] = (
		"Ownership plan is ready. Ownership is not established yet. Lifecycle extraction is not completed; selected function bodies stay in the original script and will be copied to the adopted base."
	)
	return result


## Establishes ownership: copies B exactly, writes G, validates, attaches G,
## and records provenance/baselines. Re-runs prepare immediately before writing.
## Verifies the written adopted base and generated script hashes and contents
## again before reporting success. Rolls back all transaction-owned files, temp
## files, created directories, and in-memory changes on failure.
static func commit(
	block_code_node,
	selection_report = null,
	scene_path: String = "",
	options: Dictionary = {},
) -> Dictionary:
	var prepared: Dictionary = prepare(block_code_node, selection_report, scene_path, options)
	if not bool(prepared.get("ok", false)):
		return prepared
	var block_script = prepared["block_script"]
	var target: Node = prepared["target"]
	var plan: Dictionary = prepared["plan"]
	var identity_paths: Dictionary = prepared["identity"]
	var original_path := str(prepared["original_script_path"])
	var original_sha256 := str(prepared["original_sha256"])
	var adopted_base_path := str(prepared["adopted_base_path"])
	var generated_path := str(prepared["generated_path"])
	var generated_source := str(prepared["generated_source"])
	var generated_sha256 := str(prepared["generated_sha256"])
	var source_id := str(prepared["source_id"])
	var managed_root := str(prepared["managed_root"])
	var context = prepared["context"]
	var generation = prepared["generation"]
	var baselines = prepared["baselines"]
	var selected_names: Array = prepared["selected_functions"]
	var acknowledged_items: Array = prepared["acknowledged_review_items"]
	var generated_dirs: Array = []
	var base_dirs: Array = []
	var generated_written := false
	var base_written := false
	var attach_attempted := false
	var snapshot := _snapshot_state(target, block_script)

	var before_hook := _check_failure_hook(options, STAGE_BEFORE_ADOPTED_BASE_WRITE, prepared)
	if not bool(before_hook.get("ok", false)):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_BEFORE_ADOPTED_BASE_WRITE,
			options,
			before_hook
		)
	var destination_check := _validate_write_destinations(
		generated_path, adopted_base_path, managed_root
	)
	if not bool(destination_check.get("ok", false)):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_BEFORE_ADOPTED_BASE_WRITE,
			options,
			destination_check
		)
	var pre_copy_source := Store.read_bytes(original_path)
	if (
		not bool(pre_copy_source.get("ok", false))
		or str(pre_copy_source.get("sha256", "")) != original_sha256
	):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_BEFORE_ADOPTED_BASE_WRITE,
			options,
			{
				"error_code": ERROR_SOURCE_CHANGED,
				"error": "The original script changed before copying. No files were written.",
			}
		)
	var source_bytes: PackedByteArray = pre_copy_source.get("bytes", PackedByteArray())
	if Identity.compute_bytes_sha256(source_bytes) != original_sha256:
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_BEFORE_ADOPTED_BASE_WRITE,
			options,
			{
				"error_code": ERROR_SOURCE_CHANGED,
				"error": "The in-memory original script bytes do not match the fresh preflight hash. No files were written.",
			}
		)

	var base_result := Store.write_adopted_base_bytes(
		source_bytes,
		original_sha256,
		original_path,
		adopted_base_path,
		managed_root,
		_rename_override(options)
	)
	prepared["base_write_result"] = base_result
	base_dirs = base_result.get("created_directories", [])
	if not bool(base_result.get("ok", false)):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_BEFORE_ADOPTED_BASE_WRITE,
			options,
			{
				"error_code": str(base_result.get("error_code", "adopted_base_write_failed")),
				"error": str(base_result.get("error", "Could not write adopted base copy.")),
			},
			base_dirs
		)
	base_written = true
	if str(base_result.get("original_sha256", "")) != original_sha256:
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_BEFORE_ADOPTED_BASE_WRITE,
			options,
			{
				"error_code": ERROR_SOURCE_CHANGED,
				"error": "The original script changed while the adopted base was being copied.",
			},
			base_dirs
		)
	if str(base_result.get("adopted_sha256", "")) != original_sha256:
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_BEFORE_ADOPTED_BASE_WRITE,
			options,
			{
				"error_code": ERROR_FINAL_VERIFICATION_FAILED,
				"error": "The adopted base copy byte hash does not match the original script.",
			},
			base_dirs
		)
	prepared["adopted_base_sha256"] = str(base_result.get("adopted_sha256", ""))

	var after_base_hook := _check_failure_hook(options, STAGE_AFTER_ADOPTED_BASE_WRITE, prepared)
	if not bool(after_base_hook.get("ok", false)):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_ADOPTED_BASE_WRITE,
			options,
			after_base_hook,
			base_dirs
		)
	var original_after_base := Store.read_bytes(original_path)
	if (
		not bool(original_after_base.get("ok", false))
		or str(original_after_base.get("sha256", "")) != original_sha256
	):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_ADOPTED_BASE_WRITE,
			options,
			{
				"error_code": ERROR_SOURCE_CHANGED,
				"error": "The original script changed after the adopted base was copied.",
			},
			base_dirs
		)

	var generated_bytes := generated_source.to_utf8_buffer()
	var generated_write := Store.write_new_bytes(
		generated_path, generated_bytes, managed_root, _rename_override(options)
	)
	prepared["generated_write_result"] = generated_write
	generated_dirs = generated_write.get("created_directories", [])
	if not bool(generated_write.get("ok", false)):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_ADOPTED_BASE_WRITE,
			options,
			{
				"error_code": str(generated_write.get("error_code", "generated_write_failed")),
				"error": str(generated_write.get("error", "Could not write generated ownership script.")),
			},
			_merge_directories(base_dirs, generated_dirs)
		)
	generated_written = true
	if str(generated_write.get("sha256", "")) != generated_sha256:
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_ADOPTED_BASE_WRITE,
			options,
			{
				"error_code": ERROR_FINAL_VERIFICATION_FAILED,
				"error": "Generated ownership script byte hash did not match the prepared source.",
			},
			_merge_directories(base_dirs, generated_dirs)
		)

	var loaded_base = _load_resource_script(adopted_base_path)
	if loaded_base == null or not loaded_base.can_instantiate():
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_GENERATED_WRITE,
			options,
			{
				"error_code": ERROR_BASE_LOAD_FAILED,
				"error": "The adopted base copy could not be loaded as a GDScript.",
			},
			_merge_directories(base_dirs, generated_dirs)
		)
	var collisions: Array = CollisionChecker.find_collisions(context, block_script, generation)
	prepared["collisions"] = collisions
	if not collisions.is_empty():
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_VALIDATION,
			options,
			{
				"error_code": ERROR_COLLISION_FAILED,
				"error": _errors_message(collisions, "Generated ownership script has member collisions."),
			},
			_merge_directories(base_dirs, generated_dirs)
		)
	var validation: Dictionary = Validator.validate_result(generation, context)
	prepared["validation"] = validation
	if not bool(validation.get("ok", false)):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_VALIDATION,
			options,
			{
				"error_code": ERROR_VALIDATION_FAILED,
				"error": _errors_message(validation.get("errors", []), "Generated ownership script failed validation."),
			},
			_merge_directories(base_dirs, generated_dirs)
		)

	var after_generated_hook := _check_failure_hook(options, STAGE_AFTER_GENERATED_WRITE, prepared)
	if not bool(after_generated_hook.get("ok", false)):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_GENERATED_WRITE,
			options,
			after_generated_hook,
			_merge_directories(base_dirs, generated_dirs)
		)
	var after_validation_hook := _check_failure_hook(options, STAGE_AFTER_VALIDATION, prepared)
	if not bool(after_validation_hook.get("ok", false)):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_VALIDATION,
			options,
			after_validation_hook,
			_merge_directories(base_dirs, generated_dirs)
		)

	var loaded_generated = _load_resource_script(generated_path)
	if loaded_generated == null or not loaded_generated.can_instantiate():
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_VALIDATION,
			options,
			{
				"error_code": ERROR_GENERATED_LOAD_FAILED,
				"error": "The generated ownership script could not be loaded as a GDScript.",
			},
			_merge_directories(base_dirs, generated_dirs)
		)
	if str(loaded_generated.get_source_code()) != generated_source:
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_VALIDATION,
			options,
			{
				"error_code": ERROR_GENERATED_LOAD_FAILED,
				"error": "The loaded generated script source does not match the prepared source.",
			},
			_merge_directories(base_dirs, generated_dirs)
		)
	attach_attempted = true
	target.set_script(loaded_generated)
	_restore_script_properties(target, snapshot["target_properties"])
	var attach_check := _verify_attached_chain(
		target, block_script, generated_path, adopted_base_path, source_id, planned_scene_for(plan), false
	)
	if not bool(attach_check.get("ok", false)):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_ATTACH,
			options,
			{
				"error_code": ERROR_ATTACH_FAILED,
				"error": str(attach_check.get("error", "Attached script does not match the ownership chain.")),
			},
			_merge_directories(base_dirs, generated_dirs)
		)

	var after_attach_hook := _check_failure_hook(options, STAGE_AFTER_ATTACH, prepared)
	if not bool(after_attach_hook.get("ok", false)):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_ATTACH,
			options,
			after_attach_hook,
			_merge_directories(base_dirs, generated_dirs)
		)

	var provenance := AdoptionProvenance.new()
	provenance.state = AdoptionProvenance.STATE_OWNERSHIP_READY
	provenance.original_script_path = original_path
	provenance.original_script_sha256 = original_sha256
	provenance.adopted_base_path = adopted_base_path
	provenance.adopted_base_sha256 = str(base_result.get("adopted_sha256", ""))
	provenance.generated_source_id = source_id
	provenance.scene_path = str(plan.get("scene_path", ""))
	provenance.node_path = str(plan.get("node_path", ""))
	provenance.selected_functions.assign(selected_names)
	provenance.acknowledged_review_items.assign(acknowledged_items)

	block_script.generated_script = generated_source
	block_script.version = 1
	block_script.set_generated_metadata(
		generated_path,
		str(prepared["generated_body_hash"]),
		adopted_base_path
	)
	ChangeDetector.replace_baselines(block_script, baselines)
	block_script.adoption_provenance = provenance

	var after_metadata_hook := _check_failure_hook(options, STAGE_AFTER_METADATA, prepared)
	if not bool(after_metadata_hook.get("ok", false)):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_METADATA,
			options,
			after_metadata_hook,
			_merge_directories(base_dirs, generated_dirs)
		)

	var final_check := _verify_final_state(
		target, block_script, generated_path, adopted_base_path, original_path,
		original_sha256, str(base_result.get("adopted_sha256", "")), generated_sha256,
		generated_source, source_id, str(plan.get("scene_path", "")), managed_root
	)
	if not bool(final_check.get("ok", false)):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_METADATA,
			options,
			{
				"error_code": ERROR_FINAL_VERIFICATION_FAILED,
				"error": str(final_check.get("error", "Final ownership verification failed.")),
			},
			_merge_directories(base_dirs, generated_dirs)
		)
	var baseline_report: Dictionary = ChangeDetector.detect_changes(generated_source, block_script)
	prepared["baseline_verification"] = baseline_report
	if bool(baseline_report.get("changes_detected", false)):
		return _commit_failure(
			prepared,
			target,
			block_script,
			snapshot,
			STAGE_AFTER_METADATA,
			options,
			{
				"error_code": ERROR_BASELINE_FAILED,
				"error": "Generated ownership baselines do not match the written generated script.",
			},
			_merge_directories(base_dirs, generated_dirs)
		)

	prepared["ok"] = true
	prepared["prepared"] = false
	prepared["ownership_established"] = true
	prepared["lifecycle_extraction_completed"] = false
	prepared["ownership_state"] = AdoptionProvenance.STATE_OWNERSHIP_READY
	prepared["provenance"] = provenance
	prepared["baselines"] = block_script.managed_function_baselines
	prepared["adopted_base_sha256"] = str(base_result.get("adopted_sha256", ""))
	prepared["generated_sha256"] = generated_sha256
	prepared["created_directories"] = _merge_directories(base_dirs, generated_dirs)
	prepared["rollback_ok"] = true
	prepared["rollback_errors"] = []
	prepared["message"] = (
		"Ownership established: selected functions now belong to the adopted base script B. Lifecycle extraction is not completed; function bodies remain in B and super dispatch is unchanged."
	)
	prepared["ownership_message"] = prepared["message"]
	return prepared


static func planned_scene_for(plan: Dictionary) -> String:
	return str(plan.get("scene_path", ""))


static func _normalize_selection_report(selection_report) -> Dictionary:
	if selection_report is Dictionary:
		return selection_report
	if selection_report != null and selection_report.has_method("build_report"):
		var report_value = selection_report.build_report()
		if report_value is Dictionary:
			return report_value
	return {}


static func _normalize_selected_names(value) -> Array[String]:
	var names: Array[String] = []
	if not (value is Array):
		return names
	var seen := {}
	for entry in value:
		var function_name := str(entry).strip_edges()
		if function_name.is_empty() or seen.has(function_name):
			continue
		seen[function_name] = true
		names.append(function_name)
	return names


static func _validate_acknowledgements(
	fresh_preflight: Dictionary, report: Dictionary, options: Dictionary
) -> Dictionary:
	var actual_codes := {}
	var required: Array[String] = []
	for item in _as_array(fresh_preflight.get("review_items", [])):
		var code := str(item.get("code", "")) if item is Dictionary else ""
		if code.is_empty():
			continue
		actual_codes[code] = true
		if not required.has(code):
			required.append(code)
	for warning in _as_array(fresh_preflight.get("warnings", [])):
		var code := str(warning.get("code", "")) if warning is Dictionary else ""
		if code.is_empty():
			continue
		actual_codes[code] = true
		if not required.has(code):
			required.append(code)
	required.sort()
	var provided_raw = options.get("acknowledged_review_items", [])
	if not (provided_raw is Array):
		return {
			"ok": false,
			"error_code": ERROR_INVALID_ACKNOWLEDGEMENT,
			"error": "acknowledged_review_items must be an array of fresh preflight finding codes.",
			"required": required,
			"acknowledged": [],
		}
	var provided: Array[String] = []
	var seen := {}
	for entry in provided_raw:
		var code := str(entry).strip_edges()
		if code.is_empty():
			continue
		if seen.has(code):
			continue
		seen[code] = true
		if not actual_codes.has(code):
			return {
				"ok": false,
				"error_code": ERROR_INVALID_ACKNOWLEDGEMENT,
				"error": "Acknowledgement '%s' does not match a finding in fresh preflight." % code,
				"required": required,
				"acknowledged": provided,
			}
		provided.append(code)
	for code in required:
		if not provided.has(code):
			return {
				"ok": false,
				"error_code": ERROR_ACKNOWLEDGEMENT_REQUIRED,
				"error": "Fresh preflight finding '%s' requires explicit acknowledgement before adoption." % code,
				"required": required,
				"acknowledged": provided,
			}
	provided.sort()
	return {
		"ok": true,
		"error_code": "",
		"error": "",
		"required": required,
		"acknowledged": provided,
	}


static func _validate_fresh_selection(
	fresh_preflight: Dictionary, report: Dictionary, selected_names: Array[String]
) -> Dictionary:
	var fresh_by_name := {}
	for entry in _as_array(fresh_preflight.get("functions", [])):
		if not (entry is Dictionary):
			continue
		var name := str(entry.get("name", "")).strip_edges()
		if not name.is_empty():
			fresh_by_name[name] = entry
	var report_review_acked := _normalize_selected_names(
		report.get("review_acknowledged_functions", [])
	)
	for name in report_review_acked:
		if not fresh_by_name.has(name):
			return {
				"ok": false,
				"error_code": ERROR_INVALID_REVIEW_ACKNOWLEDGEMENT,
				"error": "Review acknowledgement for missing function '%s' is not valid for fresh preflight." % name,
			}
		var ack_entry: Dictionary = fresh_by_name[name]
		if str(ack_entry.get("classification", "")) != Preflight.CLASS_REVIEW_REQUIRED:
			return {
				"ok": false,
				"error_code": ERROR_INVALID_REVIEW_ACKNOWLEDGEMENT,
				"error": "Function '%s' does not require review in fresh preflight." % name,
			}
	for name in selected_names:
		if not fresh_by_name.has(name):
			return {
				"ok": false,
				"error_code": ERROR_STALE_PREFLIGHT,
				"error": "Selected function '%s' no longer exists in fresh preflight." % name,
			}
		var entry: Dictionary = fresh_by_name[name]
		var classification := str(entry.get("classification", ""))
		if classification == Preflight.CLASS_ELIGIBLE:
			continue
		if classification == Preflight.CLASS_REVIEW_REQUIRED:
			if not report_review_acked.has(name):
				return {
					"ok": false,
					"error_code": ERROR_REVIEW_ACKNOWLEDGEMENT_REQUIRED,
					"error": "Selected function '%s' requires explicit review acknowledgement in fresh preflight." % name,
				}
			continue
		return {
			"ok": false,
			"error_code": ERROR_STALE_PREFLIGHT,
			"error": "Selected function '%s' is no longer acceptable for selection (classification: %s)." % [name, classification],
		}
	return {"ok": true, "error_code": "", "error": ""}


static func _has_tool_script_feature(fresh_preflight: Dictionary) -> bool:
	return _has_feature_kind_or_code(
		fresh_preflight, "tool_script", "tool_script_requires_review"
	)


static func _has_feature_kind_or_code(
	fresh_preflight: Dictionary, feature_kind: String, item_code: String
) -> bool:
	for feature in _as_array(fresh_preflight.get("script_features", [])):
		if feature is Dictionary and str(feature.get("kind", "")) == feature_kind:
			return true
	for item in _as_array(fresh_preflight.get("review_items", [])):
		if item is Dictionary and str(item.get("code", "")) == item_code:
			return true
	for blocker in _as_array(fresh_preflight.get("blockers", [])):
		if blocker is Dictionary and str(blocker.get("code", "")) == item_code:
			return true
	return false


static func _verify_baselines(
	baselines, managed_methods: Array, managed_hooks: Array
) -> Dictionary:
	var expected := {}
	for name in managed_methods:
		expected[str(name)] = "method:"
	for name in managed_hooks:
		expected[str(name)] = "hook:"
	var seen := {}
	for baseline in baselines:
		if baseline == null:
			return {"ok": false, "error": "Baseline extraction returned a null baseline."}
		var function_name := str(baseline.function_name)
		if not expected.has(function_name):
			return {
				"ok": false,
				"error": "Baseline extraction included unmanaged function '%s'." % function_name,
			}
		if seen.has(function_name):
			return {
				"ok": false,
				"error": "Baseline extraction returned duplicate function '%s'." % function_name,
			}
		seen[function_name] = true
		var expected_prefix := str(expected[function_name])
		if not str(baseline.section_id).begins_with(expected_prefix):
			return {
				"ok": false,
				"error": "Baseline '%s' has an unexpected section id: %s" % [
					function_name,
					str(baseline.section_id),
				],
			}
	var missing: Array[String] = []
	for name in expected:
		if not seen.has(name):
			missing.append(str(name))
	missing.sort()
	if not missing.is_empty():
		return {
			"ok": false,
			"error": "Baseline extraction missed managed function(s): %s" % ", ".join(missing),
		}
	return {"ok": true, "error": ""}


static func _managed_method_lists(declared_methods) -> Dictionary:
	var methods: Array[String] = []
	var hooks: Array[String] = []
	if declared_methods is Array:
		for entry in declared_methods:
			var name := str(entry)
			if name.is_empty():
				continue
			if name == "_flowblocks_connect_signals":
				continue
			if name.begins_with("_flowblocks_on_"):
				if not hooks.has(name):
					hooks.append(name)
			elif not methods.has(name):
				methods.append(name)
	return {"methods": methods, "hooks": hooks}


static func _snapshot_state(target: Node, block_script) -> Dictionary:
	var preserved_regions := []
	var regions = block_script.get("preserved_regions")
	if regions != null:
		for region in regions:
			if region == null:
				continue
			preserved_regions.append(PreservedCodeRegion.new(
				str(region.source),
				str(region.previous_section_id),
				str(region.next_section_id),
				int(region.order)
			))
	return {
		"target_script": target.get_script(),
		"target_properties": _snapshot_script_properties(target),
		"serialization": {
			"generated_script": str(block_script.generated_script),
			"generated_script_path": str(block_script.generated_script_path),
			"generated_script_body_hash": str(block_script.generated_script_body_hash),
			"generated_base_script_path": str(block_script.generated_base_script_path),
			"block_serialization_trees": block_script.get("block_serialization_trees"),
			"preserved_regions": preserved_regions,
			"version": int(block_script.get("version")),
			"managed_function_baselines": block_script.get("managed_function_baselines"),
			"adoption_provenance": block_script.get("adoption_provenance"),
		},
	}


static func _restore_state(target: Node, block_script, snapshot: Dictionary) -> void:
	if target != null and is_instance_valid(target):
		target.set_script(snapshot.get("target_script"))
		_restore_script_properties(target, snapshot.get("target_properties", {}))
	if block_script == null:
		return
	var serialization: Dictionary = snapshot.get("serialization", {})
	block_script.generated_script = str(serialization.get("generated_script", ""))
	block_script.generated_script_path = str(serialization.get("generated_script_path", ""))
	block_script.generated_script_body_hash = str(
		serialization.get("generated_script_body_hash", "")
	)
	block_script.generated_base_script_path = str(
		serialization.get("generated_base_script_path", "")
	)
	if serialization.has("block_serialization_trees"):
		block_script.block_serialization_trees = serialization["block_serialization_trees"]
	if serialization.has("version"):
		block_script.version = int(serialization["version"])
	if serialization.has("managed_function_baselines"):
		block_script.managed_function_baselines = serialization["managed_function_baselines"]
	if block_script.get("adoption_provenance") != null or serialization.has("adoption_provenance"):
		block_script.adoption_provenance = serialization.get("adoption_provenance")
	var regions = block_script.get("preserved_regions")
	if regions != null and serialization.has("preserved_regions"):
		regions.clear()
		for region in serialization["preserved_regions"]:
			regions.append(region)


static func _snapshot_script_properties(node: Node) -> Dictionary:
	var values := {}
	if node == null:
		return values
	for property in node.get_property_list():
		if int(property.get("usage", 0)) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			values[property.get("name")] = node.get(property.get("name"))
	return values


static func _restore_script_properties(node: Node, values: Dictionary) -> void:
	if node == null:
		return
	for property_name in values:
		node.set(property_name, values[property_name])


static func _check_failure_hook(options: Dictionary, stage: String, context_data: Dictionary) -> Dictionary:
	var hook_value = options.get("failure_hook", null)
	if hook_value == null or not (hook_value is Callable):
		return {"ok": true}
	var hook: Callable = hook_value
	if not hook.is_valid():
		return {"ok": true}
	var response = hook.call(stage, context_data)
	if response is Dictionary:
		if not bool(response.get("ok", false)):
			return {
				"ok": false,
				"error_code": str(response.get("error_code", ERROR_INJECTED_FAILURE)),
				"error": str(response.get("error", "Injected failure at %s." % stage)),
			}
		return {"ok": true}
	if response is bool and not bool(response):
		return {
			"ok": false,
			"error_code": ERROR_INJECTED_FAILURE,
			"error": "Injected failure at %s." % stage,
		}
	return {"ok": true}


static func _rename_override(options: Dictionary) -> Callable:
	var value = options.get("rename_override", null)
	if value is Callable:
		var callable: Callable = value
		if callable.is_valid():
			return callable
	return Callable()


static func _commit_failure(
	prepared: Dictionary,
	target: Node,
	block_script,
	snapshot: Dictionary,
	failed_stage: String,
	options: Dictionary,
	error_info: Dictionary,
	base_dirs: Array = [],
) -> Dictionary:
	var error_code := str(error_info.get("error_code", "adoption_failed"))
	var error_message := str(error_info.get("error", "Adoption failed."))
	_restore_state(target, block_script, snapshot)
	var rollback_errors: Array = []
	var generated_path := str(prepared.get("generated_path", ""))
	var adopted_base_path := str(prepared.get("adopted_base_path", ""))
	var generated_sha := str(prepared.get("generated_sha256", ""))
	var base_sha := str(prepared.get("adopted_base_sha256", ""))
	if base_sha.is_empty():
		base_sha = str(prepared.get("original_sha256", ""))
	if not generated_path.is_empty() and FileAccess.file_exists(generated_path):
		var generated_remove := Store.remove_created_file(generated_path, generated_sha, [])
		if generated_remove != OK:
			rollback_errors.append({
				"code": "generated_cleanup_failed",
				"message": "Could not remove transaction-owned generated file: %s" % generated_path,
			})
	if not adopted_base_path.is_empty() and FileAccess.file_exists(adopted_base_path):
		var base_remove := Store.remove_created_file(adopted_base_path, base_sha, [])
		if base_remove != OK:
			rollback_errors.append({
				"code": "adopted_base_cleanup_failed",
				"message": "Could not remove transaction-owned adopted base file: %s" % adopted_base_path,
			})
	var directory_errors: Array = Store.cleanup_empty_directories(base_dirs)
	for directory_error in directory_errors:
		rollback_errors.append(directory_error)
	prepared["ok"] = false
	prepared["ownership_established"] = false
	prepared["lifecycle_extraction_completed"] = false
	prepared["error_code"] = error_code
	prepared["error"] = error_message
	prepared["message"] = error_message
	prepared["failed_stage"] = failed_stage
	prepared["rollback_ok"] = rollback_errors.is_empty()
	prepared["rollback_errors"] = rollback_errors
	prepared["errors"] = _as_array(prepared.get("errors", []))
	prepared["errors"].append({
		"category": failed_stage,
		"code": error_code,
		"message": error_message,
	})
	return prepared


static func _verify_attached_chain(
	target: Node,
	block_script,
	generated_path: String,
	adopted_base_path: String,
	source_id: String,
	scene_path: String,
	expect_metadata: bool = false,
) -> Dictionary:
	var attached = target.get_script()
	if attached == null or not (attached is GDScript):
		return {"ok": false, "error": "The target node has no attached GDScript."}
	if str(attached.resource_path) != generated_path:
		return {"ok": false, "error": "The attached script path does not match the generated ownership script."}
	var parsed := Identity.parse_header(attached.get_source_code())
	if (
		not bool(parsed.get("valid", false))
		or not bool(parsed.get("supported", false))
		or str(parsed.get("source_id", "")) != source_id
	):
		return {"ok": false, "error": "The attached generated script header is invalid."}
	var base_script = attached.get_base_script()
	if base_script == null:
		return {"ok": false, "error": "The attached generated script has no base script."}
	if str(base_script.resource_path) != adopted_base_path:
		return {"ok": false, "error": "The attached generated script does not extend the adopted base copy."}
	var post_plan: Dictionary = Planner.plan_for_node(target, block_script, scene_path)
	if not bool(post_plan.get("ok", false)):
		return {"ok": false, "error": "The post-attach inheritance chain plan is invalid."}
	if int(post_plan.get("mode", -1)) != Planner.Mode.VISUAL_ON_TOP:
		return {"ok": false, "error": "The post-attach inheritance plan is not VISUAL_ON_TOP."}
	if str(post_plan.get("extends_target", "")) != adopted_base_path:
		return {"ok": false, "error": "The post-attach plan does not extend the adopted base copy."}
	if str(post_plan.get("generated_script_path", "")) != generated_path:
		return {"ok": false, "error": "The post-attach plan generated path does not match."}
	if str(post_plan.get("source_id", "")) != source_id:
		return {"ok": false, "error": "The post-attach plan source_id does not match."}
	if expect_metadata:
		if str(block_script.generated_script_path) != generated_path:
			return {"ok": false, "error": "Generated script metadata path is not recorded."}
		if str(block_script.generated_base_script_path) != adopted_base_path:
			return {"ok": false, "error": "Generated base script metadata path is not recorded."}
	return {"ok": true, "plan": post_plan}


static func _verify_final_state(
	target: Node,
	block_script,
	generated_path: String,
	adopted_base_path: String,
	original_path: String,
	original_sha256: String,
	adopted_sha256: String,
	generated_sha256: String,
	generated_source: String,
	source_id: String,
	scene_path: String,
	managed_root: String,
) -> Dictionary:
	var chain_check := _verify_attached_chain(
		target, block_script, generated_path, adopted_base_path, source_id, scene_path, true
	)
	if not bool(chain_check.get("ok", false)):
		return chain_check
	var base_read := Store.read_bytes(adopted_base_path)
	if (
		not bool(base_read.get("ok", false))
		or str(base_read.get("sha256", "")) != adopted_sha256
	):
		return {"ok": false, "error": "The adopted base file hash changed after writing."}
	if str(base_read.get("sha256", "")) != original_sha256:
		return {"ok": false, "error": "The adopted base is not byte-identical to the original script."}
	var generated_read := Store.read_bytes(generated_path)
	if (
		not bool(generated_read.get("ok", false))
		or str(generated_read.get("sha256", "")) != generated_sha256
	):
		return {"ok": false, "error": "The generated script file hash changed after writing."}
	if str(generated_read.get("bytes").get_string_from_utf8()) != generated_source:
		return {"ok": false, "error": "The generated script file content does not match."}
	var original_read := Store.read_bytes(original_path)
	if (
		not bool(original_read.get("ok", false))
		or str(original_read.get("sha256", "")) != original_sha256
	):
		return {"ok": false, "error": "The original script changed during adoption."}
	if not Identity.is_managed_path(generated_path, managed_root):
		return {"ok": false, "error": "The generated script is outside the managed root."}
	if not Identity.is_managed_path(adopted_base_path, managed_root):
		return {"ok": false, "error": "The adopted base is outside the managed root."}
	if generated_path == adopted_base_path or generated_path == original_path or adopted_base_path == original_path:
		return {"ok": false, "error": "Ownership paths must remain distinct."}
	var destination_check := _validate_write_destinations(
		generated_path, adopted_base_path, managed_root
	)
	if not bool(destination_check.get("ok", false)):
		return {
			"ok": false,
			"error": str(destination_check.get("error", "Managed ownership paths failed safety checks.")),
		}
	return {"ok": true}


static func _validate_write_destinations(
	generated_path: String, adopted_base_path: String, managed_root: String
) -> Dictionary:
	for check_path in [generated_path, adopted_base_path]:
		var safety := Identity.validate_managed_destination(str(check_path), managed_root)
		if not bool(safety.get("ok", false)):
			return {
				"ok": false,
				"error_code": ERROR_UNSAFE_MANAGED_PATH,
				"error": str(safety.get("error", "Managed ownership path failed safety checks.")),
				"path": str(safety.get("path", check_path)),
				"safety_error_code": str(safety.get("error_code", "")),
			}
	return {"ok": true, "error_code": "", "error": "", "path": ""}


static func _load_resource_script(path: String):
	if not FileAccess.file_exists(path):
		return null
	for cache_mode in [ResourceLoader.CACHE_MODE_IGNORE, ResourceLoader.CACHE_MODE_REPLACE]:
		var loaded = ResourceLoader.load(path, "", cache_mode)
		if loaded is GDScript and str(loaded.resource_path) == path:
			return loaded
	return null


static func _base_result(managed_root: String) -> Dictionary:
	return {
		"ok": false,
		"prepared": false,
		"ownership_established": false,
		"lifecycle_extraction_completed": false,
		"ownership_state": AdoptionProvenance.STATE_OWNERSHIP_READY,
		"ownership_message": "",
		"message": "",
		"error_code": "",
		"error": "",
		"errors": [],
		"managed_root": str(managed_root).strip_edges().simplify_path(),
		"original_script_path": "",
		"original_sha256": "",
		"adopted_base_path": "",
		"adopted_base_sha256": "",
		"generated_path": "",
		"generated_sha256": "",
		"generated_source": "",
		"source_id": "",
		"selected_functions": [],
		"acknowledged_review_items": [],
		"required_acknowledgements": [],
		"plan": {},
		"identity": {},
		"preflight": {},
		"selection_report": {},
		"baselines": [],
		"provenance": null,
		"rollback_ok": false,
		"rollback_errors": [],
	}


static func _fail_result(result: Dictionary, code: String, message: String) -> Dictionary:
	result["ok"] = false
	result["ownership_established"] = false
	result["lifecycle_extraction_completed"] = false
	result["error_code"] = code
	result["error"] = message
	result["message"] = message
	result["errors"] = _as_array(result.get("errors", []))
	result["errors"].append({
		"category": "adoption",
		"code": code,
		"message": message,
	})
	return result


static func _merge_directories(first: Array, second: Array) -> Array:
	var merged: Array = []
	for entry in first:
		if not merged.has(entry):
			merged.append(entry)
	for entry in second:
		if not merged.has(entry):
			merged.append(entry)
	return merged


static func _as_array(value) -> Array:
	if value is Array:
		return value
	return []


static func _first_item_message(items: Array) -> String:
	if items.is_empty():
		return ""
	var first = items[0]
	if first is Dictionary:
		return str(first.get("message", first.get("code", "")))
	return str(first)


static func _errors_message(items, fallback: String) -> String:
	if items is Array and not items.is_empty():
		return _first_item_message(items)
	return fallback


static func _path_exists(path: String) -> bool:
	return (
		FileAccess.file_exists(path)
		or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path))
	)
