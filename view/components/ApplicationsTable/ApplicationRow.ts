import m from 'mithril'
import { Select, type Option, type Attrs as SelectAttrs } from '../select'
import { type Application } from '../../../model/Application'

interface Attrs {
    application: Application
}

const inputClass = 'w-full text-white border border-white/30 rounded-lg p-1'

// dates travel as UTC midnight ('YYYY-MM-DD' parses as UTC), so the date picker uses the UTC date too
function toDateInput(date: Date | null | undefined): string {
    return date && !isNaN(date.getTime()) ? date.toISOString().split('T')[0] : ''
}

function fromDateInput(value: string): Date | null {
    return value ? new Date(value) : null
}

function formatDate(date: Date | null | undefined): string {
    return date && !isNaN(date.getTime()) ? date.toLocaleDateString() : ''
}

export class ApplicationRow implements m.ClassComponent<Attrs> {
    private statusTypeEditMode: boolean
    private application: Application | undefined
    private contactTypeEditMode: boolean
    // copy of the application while the whole row is edited, undefined otherwise
    private draft: Application | undefined
    constructor() {
        this.statusTypeEditMode = false
        this.contactTypeEditMode = false
    }

    oninit({attrs}: m.CVnode<Attrs>) {
        this.application = attrs.application
    }

    private async save(application: Application): Promise<boolean> {
        try {
            const response = await fetch(serverUrl + '/api/application', {
                method: 'PUT',
                headers: {
                    'Content-Type': 'application/json',
                },
                body: JSON.stringify(application),
            })
            const json = await response.json()
            if (response.ok) {
                toaster.success(json.message)
            } else {
                toaster.error(json.message)
            }
            return response.ok
        } catch (error: any) {
            toaster.error(error.message)
            return false
        }
    }

    private updateStatus(newValue: number, attrs: Attrs) {
        if (!this.application) {
            throw new Error('Application is undefined')
        }
        this.application.status_id = newValue

        // 2 => Eingang bestätigt
        if (newValue === 2) {
            this.application.acknowledgement_date = new Date()
            this.application.acknowledged_occured = true
        }

        // 3 => Absage erhalten, 9 => abgesagt
        // TODO: make as enum
        if (newValue === 3 || newValue === 9) {
            this.application.declination_date = new Date()
            this.application.declination_occured = true
        }
        this.statusTypeEditMode = false
        this.save(this.application)
    }

    private updateContactType(newValue: number, attrs: Attrs) {
        if (!this.application) {
            throw new Error('Application is undefined')
        }
        this.application.contact_type_id = newValue
        this.contactTypeEditMode = false
        this.save(this.application)
    }

    private startEdit() {
        this.draft = { ...this.application! }
    }

    private async saveEdit() {
        const draft = this.draft!
        if (!draft.applying_date) {
            toaster.error('Bewerbungsdatum fehlt')
            return
        }
        draft.acknowledged_occured = !!draft.acknowledgement_date
        draft.interview_occured = !!draft.interview_date
        draft.declination_occured = !!draft.declination_date
        if (await this.save(draft)) {
            this.application = draft
            this.draft = undefined
            m.redraw()
        }
    }

    private textInput(draft: Application, field: 'employer' | 'webpage' | 'position' | 'contact_person', placeholder: string) {
        return m('input', {
            class: inputClass,
            type: field === 'webpage' ? 'url' : 'text',
            placeholder,
            value: draft[field],
            oninput: (e: Event) => draft[field] = (e.target as HTMLInputElement).value,
        })
    }

    private dateInput(draft: Application, field: 'applying_date' | 'acknowledgement_date' | 'interview_date' | 'declination_date') {
        return m('input', {
            class: inputClass + ' scheme-dark',
            type: 'date',
            required: field === 'applying_date',
            value: toDateInput(draft[field]),
            oninput: (e: Event) => (draft as any)[field] = fromDateInput((e.target as HTMLInputElement).value),
        })
    }

    private typeSelect(draft: Application, field: 'status_id' | 'contact_type_id') {
        return m(Select, {
            selectableType: field === 'status_id' ? statusTypes : contactTypes,
            value: draft[field],
            onchange: (value: number) => draft[field] = value,
        } as SelectAttrs<Option>)
    }

    private iconButton(title: string, icon: string, onclick: () => void) {
        return m('button.cursor-pointer.rounded-lg.p-1.hover:bg-white/30', { type: 'button', title, onclick }, icon)
    }

    private viewEdit(draft: Application) {
        return m('tr.bg-blue-300/30.align-top', [
            m('td.pl-2', this.dateInput(draft, 'applying_date')),
            m('td', [this.textInput(draft, 'employer', 'Arbeitgeber'), this.textInput(draft, 'webpage', 'Webseite')]),
            m('td', this.textInput(draft, 'position', 'Position')),
            m('td', [
                m('select', {
                    class: inputClass,
                    value: draft.contact_person_gender,
                    onchange: (e: Event) => draft.contact_person_gender = (e.target as HTMLSelectElement).value,
                }, [['m', 'Herr'], ['w', 'Frau'], ['-', '-']].map(([value, label]) =>
                    m('option.text-stone-800', { value, selected: draft.contact_person_gender === value }, label)
                )),
                this.textInput(draft, 'contact_person', 'Name'),
            ]),
            m('td', this.typeSelect(draft, 'contact_type_id')),
            m('td', this.typeSelect(draft, 'status_id')),
            m('td', this.dateInput(draft, 'acknowledgement_date')),
            m('td', this.dateInput(draft, 'interview_date')),
            m('td', this.dateInput(draft, 'declination_date')),
            m('td.pr-2.whitespace-nowrap.print:hidden', [
                this.iconButton('Speichern', '✔', () => this.saveEdit()),
                this.iconButton('Abbrechen', '✖', () => this.draft = undefined),
            ]),
        ])
    }

    private viewStatusType(attrs: Attrs): m.Child {
        if (!this.application) {
            throw new Error('Application is undefined')
        }
        return this.statusTypeEditMode ?
            m(Select,
                {
                    selectableType: statusTypes,
                    value: this.application.status_id,
                    onchange: (e: number) => this.updateStatus(e, attrs),
                    label: 'Status',
                    placeholder: 'Status wählen...',
                } as SelectAttrs<Option>
            ) : m(
                'span.cursor-pointer',
                { onclick: () => this.statusTypeEditMode = !this.statusTypeEditMode },
                statusTypes.getNameById(this.application.status_id)
            )
    }

    private viewContactType(attrs: Attrs): m.Child {
        if (!this.application) {
            throw new Error('Application is undefined')
        }
        return this.contactTypeEditMode ?
            m(Select,
                {
                    selectableType: contactTypes,
                    value: this.application.contact_type_id,
                    onchange: (e: number) => this.updateContactType(e, attrs),
                    label: 'Kontaktart',
                    placeholder: 'Kontaktart wählen...',
                } as SelectAttrs<Option>
            ) : m(
                'span.cursor-pointer',
                { onclick: () => this.contactTypeEditMode = !this.contactTypeEditMode },
                contactTypes.getNameById(this.application.contact_type_id)
            )
    }

    view({attrs}: m.CVnode<Attrs>) {
        if (!this.application) {
            throw new Error('Application is undefined')
        }
        if (this.draft) {
            return this.viewEdit(this.draft)
        }
        const app = this.application
        let contactPersonWithGender = app.contact_person
        if (app.contact_person && app.contact_person !== '-') {
            if (app.contact_person_gender === 'm') {
            contactPersonWithGender = 'Herr '
            } else if (app.contact_person_gender === 'w') {
            contactPersonWithGender = 'Frau '
            }
            contactPersonWithGender += app.contact_person
        }
        //return m('tr.hover:bg-blue-300.hover:text-stone-950.print:border-stone-950.print:border-solid.print:border-b-1', { key: app.id }, [
        return m('tr.hover:bg-blue-300.hover:text-stone-950.print:border-neutral-600.print:border-dotted.print:border-b-2', { key: app.id }, [
            m('td.pl-2', formatDate(app.applying_date)),
            //m('td', app.employer),
            m('td', m('a', { href: app.webpage, target: '_blank' }, app.employer)),
            m('td', app.position),
            m('td', contactPersonWithGender),
            m('td', this.viewContactType(attrs)),
            m('td', this.viewStatusType(attrs)),
            m('td', formatDate(app.acknowledgement_date)),
            m('td', formatDate(app.interview_date)),
            m('td', formatDate(app.declination_date)),
            m('td.pr-2.print:hidden', this.iconButton('Bearbeiten', '✎', () => this.startEdit())),
        ])
    }
}
