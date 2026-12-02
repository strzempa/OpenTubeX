import { shallowRef } from 'vue'

/**
 * The Home page that is on screen in this window, if any. The header's
 * customize button opens that page's section customizer.
 * @type {import('vue').ShallowRef<{ customizing: import('vue').Ref<boolean> } | null>}
 */
export const presentedHomePage = shallowRef(null)

/** Whether the header has room for the customize button; Home shows its own otherwise */
export const headerHasHomeCustomizeButton = shallowRef(false)
