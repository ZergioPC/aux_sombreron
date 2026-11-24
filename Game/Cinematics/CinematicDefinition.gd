class_name CinematicDefinition
extends Resource

## Definición de una cinemática.
##
## [member id] es el identificador con el que se solicita la cinemática.
## [member camera_animation] es el nombre de la animación dentro de la
## librería "cinematics" del AnimationPlayer del CinematicController.
## [member attacker_animation] y [member target_animation] son clips existentes
## de los personajes; si el clip del objetivo no existe se usa "idle".
##
## Los flags de comportamiento permiten reutilizar el mismo controller para
## captura, descubrimiento y reacciones. Los valores por defecto preservan el
## contrato de la cinemática de captura original.

## Identificador usado al solicitar la cinemática.
@export var id: StringName = &""
## Nombre de la animación de cámara en la librería "cinematics".
@export var camera_animation: StringName = &""
## Clip del atacante. Si no existe, se usa "idle".
@export var attacker_animation: StringName = &"attack"
## Clip del objetivo. Si no existe, se usa "idle".
@export var target_animation: StringName = &"attack"

@export_group("Behavior")
## Si true, la pista de captura ejecuta HuntManager.complete_current_target().
@export var captures_target: bool = true
## Si true, al finalizar (no cancelada) llama a HuntManager.reset_npcs_to_spawn().
@export var resets_npcs_on_finish: bool = true
## Si true, al finalizar (no cancelada) llama a HuntManager.continue_hunt().
@export var continues_hunt_on_finish: bool = true
## Si true, valida que el objetivo sea NPCBase, is_hunt_target y current_target.
@export var requires_hunt_target: bool = true
## Si true, exige un objetivo válido. Permite false para reacciones solo del atacante.
@export var requires_target: bool = true
