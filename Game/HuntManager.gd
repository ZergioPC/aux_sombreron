extends Node

## Gestor de la caza.
##
## Elige aleatoriamente un objetivo entre los NPC enemigos disponibles, gestiona
## su captura y decide si la caza continúa. No contiene decisiones de
## comportamiento de NPC: solo selecciona y comunica mediante señales.

## Se emite cuando cambia el objetivo de caza. [param target] puede ser null.
signal target_changed(target)
## Se emite cuando un objetivo ha sido capturado. [param target] es el NPC capturado.
signal target_captured(target)
## Se emite cuando el objetivo de caza escapa a su zona segura.
signal target_escaped(target)
## Se emite cuando no quedan enemigos disponibles para la caza.
signal hunt_finished

## Nombre del estado que excluye a un NPC como candidato de caza.
const ESCAPE_STATE := &"escape"

## Objetivo de caza actual, o null si no hay ninguno.
var current_target: NPCBase = null

## Evita que la reaparición de NPC dispare una selección automática: el reset
## elige el nuevo objetivo explícitamente al terminar.
var _is_resetting: bool = false


func _ready() -> void:
	# Los NPC pueden añadirse más tarde; reaccionamos a su registro en el árbol.
	get_tree().node_added.connect(_on_node_added)
	_start_hunt.call_deferred()


# -----------------------------------------------------------------------------
# SELECCIÓN DE OBJETIVO
# -----------------------------------------------------------------------------

## Elige aleatoriamente un enemigo disponible como objetivo de caza.
## Si no hay candidatos, deja el objetivo en null y emite [signal hunt_finished].
func select_random_target() -> void:
	if GameState.is_cinematic_active:
		return

	var candidates := _get_available_enemies()

	if candidates.is_empty():
		_set_current_target(null)
		hunt_finished.emit()
		return

	var index := randi() % candidates.size()
	_set_current_target(candidates[index])
	print(candidates[index].name)


## Completa la captura del objetivo actual: le quita la marca, lo hace
## desaparecer y emite [signal target_captured]. No elige un nuevo objetivo.
func complete_current_target() -> void:
	var target := current_target
	_set_current_target(null)

	if target == null or not is_instance_valid(target):
		return

	target.is_captured = true

	# El capturado no debe volver a aparecer en el siguiente reset.
	NPCRespawnManager.mark_captured(target)

	target.despawn()

	# Capturar al objetivo devuelve el estado global a su condición inicial de
	# sigilo: se limpia el descubrimiento y se desbloquea el cambio de forma.
	# Se usa clear_discovery (no solo unlock) para que los NPC reposicionados en
	# el reset no hereden un descubrimiento ya resuelto. Es seguro hacerlo aquí,
	# en mitad de la cinemática: clear_discovery no toca la pausa ni la forma.
	GameState.clear_discovery()

	target_captured.emit(target)


## Reanuda la caza tras una captura o una cinemática, eligiendo un nuevo objetivo.
func continue_hunt() -> void:
	if GameState.is_cinematic_active:
		return
	select_random_target()


## Devuelve a su posición de aparición a todos los NPC vivos no capturados.
##
## Se llama al terminar una cinemática de captura, antes de elegir un nuevo
## objetivo, para que la selección se haga con los NPC ya reposicionados.
func reset_npcs_to_spawn() -> void:
	_is_resetting = true

	# Los NPC que huyeron y desaparecieron vuelven a existir en su spawn.
	NPCRespawnManager.respawn_missing()

	for node in get_tree().get_nodes_in_group(&"npc"):
		if not (node is NPCBase) or not is_instance_valid(node):
			continue

		var npc := node as NPCBase

		# Los señuelos no tienen spawn propio ni deben sobrevivir al reset.
		if npc.is_decoy:
			if not npc.is_queued_for_deletion():
				npc.despawn()
			continue

		if npc.is_captured or npc.is_queued_for_deletion():
			continue

		npc.return_to_spawn()

	_is_resetting = false


## Indica si un NPC puede convertirse en objetivo de caza.
func is_available_for_hunt(npc: Node) -> bool:
	if not (npc is NPCBase) or not is_instance_valid(npc):
		return false

	var candidate := npc as NPCBase

	# Los señuelos nunca son objetivos de caza.
	if candidate.is_decoy:
		return false

	if candidate.classification != NPCBase.Classification.ENEMY:
		return false

	if candidate.is_queued_for_deletion() or candidate.is_captured:
		return false

	if candidate == current_target:
		return false

	if _is_escaping(candidate):
		return false

	return true


## Restablece el gestor a su estado inicial.
func reset() -> void:
	if current_target != null and is_instance_valid(current_target):
		current_target.set_hunt_target(false)
	current_target = null


# -----------------------------------------------------------------------------
# ARRANQUE DIFERIDO
# -----------------------------------------------------------------------------

## Espera un frame para dar tiempo a que la escena y sus NPC se registren.
func _start_hunt() -> void:
	await get_tree().process_frame

	# Conecta escapes de NPC que ya estuvieran en la escena.
	for node in get_tree().get_nodes_in_group(&"npc"):
		if node is NPCBase and not (node as NPCBase).is_decoy:
			_connect_escaped_signal(node as NPCBase)

	if current_target != null or GameState.is_cinematic_active:
		return

	# Si la escena todavía no ha cargado sus NPC, _on_node_added se encargará.
	if get_tree().get_nodes_in_group(&"npc").is_empty():
		return

	select_random_target()


## Selecciona objetivo cuando aparece un NPC y aún no hay ninguno elegido.
func _on_node_added(node: Node) -> void:
	if not (node is NPCBase):
		return

	var npc := node as NPCBase

	# Los señuelos no participan en la selección de objetivos.
	if npc.is_decoy:
		return

	_connect_escaped_signal(npc)

	if _is_resetting:
		return

	if GameState.is_cinematic_active or current_target != null:
		return

	# node_added se emite antes del _ready del NPC, donde se une al grupo "npc".
	if not npc.is_node_ready():
		await npc.ready

	if not is_instance_valid(npc):
		return

	if _is_resetting:
		return

	if current_target == null and not GameState.is_cinematic_active:
		select_random_target()


## Conecta la señal de escape para que un objetivo que huye sin ser capturado
## no deje una referencia liberada en [member current_target].
func _connect_escaped_signal(npc: NPCBase) -> void:
	if npc == null or not is_instance_valid(npc):
		return

	if not npc.escaped.is_connected(_on_npc_escaped):
		npc.escaped.connect(_on_npc_escaped)


func _on_npc_escaped(npc: NPCBase) -> void:
	if npc != current_target:
		return

	target_escaped.emit(npc)

	# El objetivo llegó a su zona segura: la partida vuelve al estado inicial de
	# sigilo, igual que ocurre al capturarlo. Solo se limpia GameState; el resto
	# del flujo de caza (NPC y selección de objetivo) se deja como estaba.
	GameState.clear_discovery()

	# El NPC está a punto de desaparecer: soltar el objetivo antes de pedir la
	# cinemática de reacción. La selección del siguiente objetivo la hace el
	# controller al terminar, o el fallback si no hay cinemática.
	_set_current_target(null)

	var controller := get_tree().get_first_node_in_group(
		&"cinematic_controller"
	) as CinematicController
	var sombreron := _get_sombreron()

	if controller != null and sombreron != null:
		var started := controller.play_cinematic(
			sombreron, null, &"target_escapo"
		)
		if started:
			# Si la cinemática se cancela, no habrá continue_hunt automático.
			# Este respaldo evita dejar la caza sin objetivo.
			_ensure_hunt_continues_after_cinematic(controller, &"target_escapo")
			return

	select_random_target.call_deferred()


# -----------------------------------------------------------------------------
# HELPERS
# -----------------------------------------------------------------------------

func _set_current_target(target: NPCBase) -> void:
	if current_target == target:
		return

	if current_target != null and is_instance_valid(current_target):
		current_target.set_hunt_target(false)

	current_target = target

	if current_target != null:
		current_target.set_hunt_target(true)

	target_changed.emit(current_target)


func _get_available_enemies() -> Array[NPCBase]:
	var result: Array[NPCBase] = []

	for node in get_tree().get_nodes_in_group(&"npc"):
		if is_available_for_hunt(node):
			result.append(node as NPCBase)

	return result


func _is_escaping(npc: NPCBase) -> bool:
	if npc.state_machine == null:
		return false
	return npc.state_machine.current_state_name == ESCAPE_STATE


## Devuelve el nodo Sombreron del jugador, incluso si no está activo.
func _get_sombreron() -> Node3D:
	var player := get_tree().get_first_node_in_group(&"player")
	if player == null:
		return null

	var sombreron := player.get_node_or_null("Sombreron") as Node3D
	if sombreron != null:
		return sombreron

	if player.has_method(&"get_active_character"):
		var active := player.get_active_character() as Node3D
		if active != null and active.name == &"Sombreron":
			return active

	return null


## Respaldo por si la cinemática de escape se cancela: evita dejar la caza sin
## objetivo. Se conecta una sola vez por solicitud.
func _ensure_hunt_continues_after_cinematic(
	controller: CinematicController, cinematic_id: StringName
) -> void:
	if controller == null or not is_instance_valid(controller):
		return

	# Evita conexiones duplicadas si el mismo controller emite varias veces.
	if controller.cinematic_cancelled.is_connected(_on_escape_cinematic_cancelled):
		return

	# Guardamos el id esperado en una propiedad temporal de un Callable no es
	# necesario: filtramos por id en el callback.
	if not controller.cinematic_finished.is_connected(_on_escape_cinematic_finished):
		controller.cinematic_finished.connect(_on_escape_cinematic_finished)
	controller.cinematic_cancelled.connect(_on_escape_cinematic_cancelled)


func _on_escape_cinematic_finished(cinematic_id: StringName, _captured: bool) -> void:
	if cinematic_id != &"target_escapo":
		return
	_disconnect_escape_cinematic_callbacks()


func _on_escape_cinematic_cancelled(cinematic_id: StringName) -> void:
	if cinematic_id != &"target_escapo":
		return
	_disconnect_escape_cinematic_callbacks()
	if current_target == null and not GameState.is_cinematic_active:
		select_random_target.call_deferred()


func _disconnect_escape_cinematic_callbacks() -> void:
	var controller := get_tree().get_first_node_in_group(
		&"cinematic_controller"
	) as CinematicController
	if controller == null or not is_instance_valid(controller):
		return
	if controller.cinematic_finished.is_connected(_on_escape_cinematic_finished):
		controller.cinematic_finished.disconnect(_on_escape_cinematic_finished)
	if controller.cinematic_cancelled.is_connected(_on_escape_cinematic_cancelled):
		controller.cinematic_cancelled.disconnect(_on_escape_cinematic_cancelled)
