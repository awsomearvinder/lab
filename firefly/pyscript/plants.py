@time_trigger("once(08:00:00)")
def turn_on_lights():
    switch.turn_on(entity_id="switch.office_plants")

@time_trigger("once(16:00:00)")
def turn_off_lights():
    switch.turn_off(entity_id="switch.office_plants")
