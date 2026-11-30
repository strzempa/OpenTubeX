import shaka from 'shaka-player'
import { h, render, watch } from 'vue'
import { Icon } from '@iconify/vue/offline'

import i18n from '../../../i18n/index'
import { currentIconPack } from '../../../icons/iconPackState'
import { resolveIconifyId } from '../../../icons/resolveIconifyId'

/**
 * Creates the More entry of the phone player menu, a submenu holding the
 * controls that are not needed as often as the quality and the speed.
 *
 * Shaka builds a group's children while its constructor runs, so the names
 * come from a function rather than from a field of the instance.
 * @param {() => string[]} getChildNames
 * @param {EventTarget} events
 * @param {HTMLElement} parent
 * @param {shaka.ui.Controls} controls
 */
export function createMoreSettingsGroup(getChildNames, events, parent, controls) {
  class MoreSettingsGroup extends shaka.ui.MenuGroup {
    constructor() {
      super(parent, controls, '')
      this.button.classList.add('ft-more-settings-button')

      const svg = this.icon.getSvgElement()
      svg.setAttribute('aria-hidden', 'true')

      /** @private */
      this.stopIconWatch_ = watch(currentIconPack, () => {
        svg.setAttribute('viewBox', '0 0 24 24')
        render(h(Icon, { icon: resolveIconifyId('ellipsis'), width: 24, height: 24 }), svg)
      }, { immediate: true })

      this.eventManager.listen(events, 'localeChanged', () => {
        this.updateLocalizedStrings()
      })
    }

    getName() {
      return i18n.global.t('More')
    }

    getChildElementNames() {
      // Shaka creates the children right after this, and they read the
      // class of their parent when they are created.
      this.menu.classList.add('ft-more-settings-menu')
      return getChildNames()
    }

    release() {
      this.stopIconWatch_()
      render(null, this.icon.getSvgElement())
      super.release()
    }
  }

  return new MoreSettingsGroup()
}
