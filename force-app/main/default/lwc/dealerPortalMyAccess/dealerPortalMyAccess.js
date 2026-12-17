import { LightningElement, track } from 'lwc';
import getMyAccess from '@salesforce/apex/DealerPortalMyAccessController.getMyAccess';
import setFeatureAccess from '@salesforce/apex/DealerPortalMyAccessController.setFeatureAccess';
import getDealerTeam from '@salesforce/apex/DealerPortalMyAccessController.getDealerTeam';
import setTeamMemberRole from '@salesforce/apex/DealerPortalMyAccessController.setTeamMemberRole';
import setTeamMemberFeature from '@salesforce/apex/DealerPortalMyAccessController.setTeamMemberFeature';
import setTeamMemberLocation from '@salesforce/apex/DealerPortalMyAccessController.setTeamMemberLocation';
import createDealerLocation from '@salesforce/apex/DealerPortalMyAccessController.createDealerLocation';

export default class DealerPortalMyAccess extends LightningElement {
    @track data;
    @track isLoading = true;
    @track error;
    @track toggleError;
    @track savingKeys = {};
    @track savedKeys = {};

    @track teamData;
    @track teamLoading = false;
    @track teamError;
    @track teamSaving = {};
    @track savedTeam = {};
    @track expandedTeam = {};

    @track showLocationForm = false;
    @track locationForm = {};
    @track locationFormError;
    @track locationSaving = false;
    @track fieldErrors = {};

    timers = [];

    disconnectedCallback() {
        this.timers.forEach((t) => clearTimeout(t));
        this.timers = [];
    }

    flashSaved(prop, key) {
        const next = Object.assign({}, this[prop], { [key]: true });
        this[prop] = next;
        const timer = setTimeout(() => {
            const cleared = Object.assign({}, this[prop]);
            delete cleared[key];
            this[prop] = cleared;
        }, 1600);
        this.timers.push(timer);
    }

    async loadTeam() {
        this.teamLoading = true;
        this.teamError = null;
        try {
            this.teamData = await getDealerTeam();
        } catch (err) {
            this.teamError = this.extractError(err);
            this.teamData = undefined;
        } finally {
            this.teamLoading = false;
        }
    }

    handleTeamExpand(event) {
        const contactId = event.currentTarget.dataset.contact;
        if (!contactId) {
            return;
        }
        const isOpen = this.expandedTeam[contactId] === true;
        this.expandedTeam = Object.assign({}, this.expandedTeam, { [contactId]: !isOpen });
    }

    async handleTeamToggle(event) {
        const contactId = event.target.dataset.contact;
        const kind = event.target.dataset.kind;
        const enabled = event.target.checked === true;
        if (!contactId || this.teamSaving[contactId] === true) {
            return;
        }
        this.teamError = null;
        this.teamSaving = Object.assign({}, this.teamSaving, { [contactId]: true });
        try {
            let result;
            if (kind === 'role') {
                result = await setTeamMemberRole({
                    contactId: contactId,
                    role: event.target.dataset.value,
                    enabled: enabled
                });
            } else if (kind === 'location') {
                result = await setTeamMemberLocation({
                    contactId: contactId,
                    locationId: event.target.dataset.value,
                    enabled: enabled
                });
            } else {
                result = await setTeamMemberFeature({
                    contactId: contactId,
                    featureKey: event.target.dataset.key,
                    enabled: enabled
                });
            }
            this.teamData = result;
            this.flashSaved('savedTeam', contactId);
        } catch (err) {
            this.teamError = this.extractError(err);
            await this.refreshTeam();
        } finally {
            const next = Object.assign({}, this.teamSaving);
            delete next[contactId];
            this.teamSaving = next;
        }
    }

    async refreshTeam() {
        try {
            this.teamData = await getDealerTeam();
        } catch (err) {
            // Keep the last known state; the team error is already shown.
        }
    }

    todayIso() {
        const now = new Date();
        const month = String(now.getMonth() + 1).padStart(2, '0');
        const day = String(now.getDate()).padStart(2, '0');
        return now.getFullYear() + '-' + month + '-' + day;
    }

    handleOpenLocationForm() {
        this.locationFormError = null;
        this.fieldErrors = {};
        this.locationForm = {
            name: '',
            siteCode: '',
            street: '',
            city: '',
            province: '',
            postalCode: '',
            locationStatus: 'Active',
            coverageType: 'Shared',
            activeFrom: this.todayIso()
        };
        this.showLocationForm = true;
    }

    handleCloseLocationForm() {
        this.showLocationForm = false;
        this.locationFormError = null;
        this.fieldErrors = {};
    }

    handleLocationFieldChange(event) {
        const field = event.target.dataset.field;
        if (!field) {
            return;
        }
        const value = event.detail && event.detail.value !== undefined
            ? event.detail.value
            : event.target.value;
        this.locationForm = Object.assign({}, this.locationForm, { [field]: value });
        if (this.fieldErrors && this.fieldErrors[field]) {
            const next = Object.assign({}, this.fieldErrors);
            delete next[field];
            this.fieldErrors = next;
        }
    }

    async handleCreateLocation() {
        if (this.locationSaving) {
            return;
        }
        const form = this.locationForm || {};
        const errors = {};
        if (!form.name || !form.name.trim()) {
            errors.name = 'Location name is required.';
        }
        if (!form.siteCode || !form.siteCode.trim()) {
            errors.siteCode = 'Site code is required.';
        }
        if (Object.keys(errors).length > 0) {
            this.fieldErrors = errors;
            this.locationFormError = null;
            return;
        }
        this.fieldErrors = {};
        this.locationFormError = null;
        this.locationSaving = true;
        try {
            const result = await createDealerLocation({
                name: form.name.trim(),
                siteCode: form.siteCode.trim(),
                street: form.street || null,
                city: form.city || null,
                province: form.province || null,
                postalCode: form.postalCode || null,
                locationStatus: form.locationStatus || null,
                coverageType: form.coverageType || null,
                activeFrom: form.activeFrom || null
            });
            this.teamData = result;
            this.showLocationForm = false;
            await this.refreshAccess();
        } catch (err) {
            this.locationFormError = this.extractError(err);
        } finally {
            this.locationSaving = false;
        }
    }

    async handleFeatureToggle(event) {
        const key = event.target.dataset.key;
        const enabled = event.target.checked === true;
        if (!key || this.savingKeys[key] === true) {
            return;
        }
        this.toggleError = null;
        this.savingKeys = Object.assign({}, this.savingKeys, { [key]: true });
        try {
            const result = await setFeatureAccess({ featureKey: key, enabled: enabled });
            this.data = result;
            this.flashSaved('savedKeys', key);
        } catch (err) {
            this.toggleError = this.extractError(err);
            await this.refreshAccess();
        } finally {
            const next = Object.assign({}, this.savingKeys);
            delete next[key];
            this.savingKeys = next;
        }
    }

    async refreshAccess() {
        try {
            this.data = await getMyAccess();
        } catch (err) {
            // Keep the last known state; the toggle error is already shown.
        }
    }

    get canEditFeatures() {
        return this.data !== undefined && this.data !== null && this.data.canEditFeatures === true;
    }

    connectedCallback() {
        this.loadAccess();
    }

    async loadAccess() {
        this.isLoading = true;
        this.error = null;
        try {
            const result = await getMyAccess();
            this.data = result;
            if (result && result.canManageTeam === true) {
                await this.loadTeam();
            }
        } catch (err) {
            this.error = this.extractError(err);
        } finally {
            this.isLoading = false;
        }
    }

    extractError(err) {
        if (!err) {
            return 'Unknown error';
        }
        if (Array.isArray(err.body) && err.body.length > 0) {
            return err.body[0].message || err.message || 'Unknown error';
        }
        if (err.body && err.body.message) {
            return err.body.message;
        }
        return err.message || String(err);
    }

    get hasData() {
        return this.data !== undefined && this.data !== null;
    }

    get accessBannerClass() {
        if (this.data && this.data.accessDenied) {
            return 'access-banner denied';
        }
        if (this.data && !this.data.isPortalUser) {
            return 'access-banner neutral';
        }
        return 'access-banner';
    }

    get accessIcon() {
        if (this.data && this.data.accessDenied) {
            return 'utility:error';
        }
        if (this.data && !this.data.isPortalUser) {
            return 'utility:info';
        }
        return 'utility:lock';
    }

    get identityName() {
        const i = this.data && this.data.identity;
        if (!i) {
            return '';
        }
        return i.name || i.contactName || 'Portal user';
    }

    get identityMeta() {
        const i = this.data && this.data.identity;
        if (!i) {
            return '';
        }
        const parts = [];
        if (i.title) {
            parts.push(i.title);
        }
        if (i.email) {
            parts.push(i.email);
        }
        if (i.dealerName) {
            parts.push(i.dealerName + (i.dealerCode ? ' (' + i.dealerCode + ')' : ''));
        }
        return parts.join(' · ');
    }

    get identityInitials() {
        return this.initialsFor(this.identityName);
    }

    initialsFor(name) {
        const parts = (name || '').trim().split(/\s+/).filter(function (p) { return p; });
        if (parts.length === 0) {
            return '?';
        }
        if (parts.length === 1) {
            return parts[0].substring(0, 2).toUpperCase();
        }
        return (parts[0].charAt(0) + parts[parts.length - 1].charAt(0)).toUpperCase();
    }

    get identityRows() {
        if (!this.data || !this.data.identity) {
            return [];
        }
        const i = this.data.identity;
        return [
            { label: 'User', value: i.name || '—' },
            { label: 'Contact', value: i.contactLinked ? (i.contactName || '—') : 'Not linked' },
            { label: 'Dealer', value: i.dealershipLinked ? (i.dealerName || '—') : 'Not linked' },
            { label: 'Dealer code', value: i.dealerCode || '—' },
            { label: 'Profile', value: i.profileName || '—' },
            { label: 'User type', value: i.userType || '—' },
            { label: 'Email', value: i.email || '—' },
            { label: 'Phone', value: i.phone || '—' },
            { label: 'Title', value: i.title || '—' },
            { label: 'Dealership portal access', value: i.dealershipPortalAccess || '—' }
        ];
    }

    get featureChips() {
        return this.data && this.data.features ? this.data.features : [];
    }

    get hasFeatures() {
        return this.featureChips.length > 0;
    }

    normalize(value) {
        return (value || '').trim().toLowerCase();
    }

    formatDate(value) {
        if (!value) {
            return '';
        }
        const raw = String(value);
        const match = raw.match(/^(\d{4})-(\d{2})-(\d{2})/);
        if (!match) {
            return raw;
        }
        const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
        const monthIndex = parseInt(match[2], 10) - 1;
        const monthLabel = months[monthIndex] || match[2];
        const day = parseInt(match[3], 10);
        return day + ' ' + monthLabel + ' ' + match[1];
    }

    buildWindowText(from, to) {
        const fromText = this.formatDate(from);
        const toText = this.formatDate(to);
        if (fromText && toText) {
            return fromText + ' → ' + toText;
        }
        if (fromText) {
            return 'from ' + fromText;
        }
        if (toText) {
            return 'until ' + toText;
        }
        return '';
    }

    statusPillClass(statusLabel) {
        const key = this.normalize(statusLabel);
        if (key === 'active') {
            return 'pill pill-success';
        }
        if (key === 'inactive') {
            return 'pill pill-danger';
        }
        return 'pill pill-warn';
    }

    buildCoverageItem(cov, index) {
        const active = cov.isActive === true;
        return {
            key: 'cov-' + index,
            index: index,
            coverageType: cov.coverageType || 'Coverage',
            locationName: cov.locationName || 'Location not set',
            siteCode: cov.siteCode || '',
            city: cov.city || '',
            province: cov.province || '',
            activeText: active ? 'Active' : 'Inactive',
            badgeClass: active ? 'pill pill-success' : 'pill pill-danger',
            windowText: this.buildWindowText(cov.activeFrom, cov.activeTo)
        };
    }

    get locationCoverageRows() {
        const locs = (this.data && this.data.locations) ? this.data.locations : [];
        const covs = (this.data && this.data.coverage) ? this.data.coverage : [];
        const covItems = covs.map((cov, index) => this.buildCoverageItem(cov, index));
        const used = [];

        const rows = locs.map((loc, index) => {
            const locSite = this.normalize(loc.siteCode);
            const locName = this.normalize(loc.name);
            const matched = [];
            covItems.forEach(function (item) {
                if (used.indexOf(item.index) !== -1) {
                    return;
                }
                const covSite = item.siteCode.trim().toLowerCase();
                const covName = item.locationName.trim().toLowerCase();
                let matchedRow = false;
                if (locSite && covSite) {
                    matchedRow = locSite === covSite;
                } else if (locName && covName) {
                    matchedRow = locName === covName;
                }
                if (matchedRow) {
                    used.push(item.index);
                    matched.push(item);
                }
            });
            const summary = [loc.siteCode, loc.city, loc.province]
                .filter(function (v) { return v; })
                .join(' · ');
            const address = [loc.street, loc.postalCode]
                .filter(function (v) { return v; })
                .join(' ');
            const statusLabel = loc.status || (loc.isActive ? 'Active' : 'Inactive');
            return {
                key: 'combo-loc-' + index,
                rowClass: loc.isPrimary ? 'combo-row primary' : 'combo-row',
                name: loc.name || 'Dealer location',
                summary: summary || '—',
                address: address || '',
                statusLabel: statusLabel,
                statusClass: this.statusPillClass(statusLabel),
                showStatus: statusLabel ? true : false,
                isPrimary: loc.isPrimary === true,
                isActive: loc.isActive === true,
                isUnmapped: false,
                unmappedNote: '',
                coverage: matched,
                hasCoverage: matched.length > 0
            };
        });

        covItems.forEach(function (item) {
            if (used.indexOf(item.index) !== -1) {
                return;
            }
            const summary = [item.siteCode, item.city, item.province]
                .filter(function (v) { return v; })
                .join(' · ');
            rows.push({
                key: 'combo-cov-' + item.index,
                rowClass: 'combo-row dealer-coverage-row',
                name: item.locationName,
                summary: summary || '—',
                address: '',
                statusLabel: '',
                statusClass: '',
                showStatus: false,
                isPrimary: false,
                isActive: true,
                isUnmapped: true,
                unmappedNote: 'Not mapped to you — dealer-level coverage.',
                coverage: [item],
                hasCoverage: true
            });
        });

        return rows;
    }

    get hasLocationCoverageRows() {
        return this.locationCoverageRows.length > 0;
    }

    get checks() {
        if (!this.data || !this.data.checks) {
            return [];
        }
        const canEdit = this.canEditFeatures === true;
        return this.data.checks.map((check) => {
            let badgeClass = 'check-badge granted';
            if (check.bypassed) {
                badgeClass = 'check-badge bypassed';
            } else if (!check.granted) {
                badgeClass = 'check-badge missing';
            }
            const saving = this.savingKeys[check.key] === true;
            const editable = canEdit && check.bypassed !== true;
            let statusLabel = check.granted ? 'Granted' : 'Not granted';
            if (check.bypassed) {
                statusLabel = 'Not restricted';
            }
            return {
                key: check.key,
                label: check.label,
                description: check.description,
                detail: check.detail,
                source: check.source,
                statusLabel: statusLabel,
                granted: check.granted === true,
                badgeClass: badgeClass,
                editable: editable,
                saving: saving,
                saved: this.savedKeys[check.key] === true && !saving,
                isDisabled: !editable || saving,
                rowClass: editable ? 'check-row editable' : 'check-row'
            };
        });
    }

    get canManageTeam() {
        return this.data !== undefined && this.data !== null && this.data.canManageTeam === true;
    }

    get hasTeamMembers() {
        return this.teamMembers.length > 0;
    }

    get teamMembers() {
        const dir = this.teamData;
        if (!dir || !dir.members) {
            return [];
        }
        const roleOpts = dir.roleOptions || [];
        const featureOpts = dir.featureOptions || [];
        const locationOpts = this.dealerLocations;
        return dir.members.map((m) => {
            const saving = this.teamSaving[m.contactId] === true;
            const roles = (m.roles || []).map((r) => this.normalize(r));
            const featureKeys = (m.featureKeys || []).map((k) => this.normalize(k));
            const locationIds = (m.locationIds || []).map((v) => String(v));
            const metaParts = [m.title, m.email]
                .filter(function (v) { return v; });
            const expanded = this.expandedTeam[m.contactId] === true;

            const roleOptions = roleOpts.map((o) => ({
                id: m.contactId + '-role-' + o.value,
                value: o.value,
                label: o.label,
                checked: roles.indexOf(this.normalize(o.value)) !== -1,
                disabled: saving
            }));
            const featureOptions = featureOpts.map((f) => ({
                id: m.contactId + '-feat-' + f.key,
                featureKey: f.key,
                label: f.label,
                checked: featureKeys.indexOf(this.normalize(f.key)) !== -1,
                disabled: saving
            }));
            const locationOptions = locationOpts.map((l) => ({
                id: m.contactId + '-loc-' + l.locationId,
                value: l.locationId,
                label: l.label,
                checked: locationIds.indexOf(String(l.locationId)) !== -1,
                disabled: saving
            }));

            const chips = [];
            const grantedRoles = roleOptions.filter((o) => o.checked);
            grantedRoles.forEach((o) => {
                chips.push({
                    key: m.contactId + '-rc-' + o.value,
                    label: o.label,
                    cls: 'chip chip-brand'
                });
            });
            if (grantedRoles.length === 0) {
                chips.push({
                    key: m.contactId + '-rc-none',
                    label: 'No role',
                    cls: 'chip chip-neutral'
                });
            }
            if (featureOptions.length > 0) {
                const grantedFeatures = featureOptions.filter((o) => o.checked).length;
                chips.push({
                    key: m.contactId + '-fc',
                    label: grantedFeatures + ' of ' + featureOptions.length + ' permissions',
                    cls: 'chip chip-neutral'
                });
            }
            if (locationOptions.length > 0) {
                const grantedLocations = locationOptions.filter((o) => o.checked).length;
                chips.push({
                    key: m.contactId + '-lc',
                    label: grantedLocations + ' of ' + locationOptions.length + ' locations',
                    cls: 'chip chip-neutral'
                });
            }

            return {
                contactId: m.contactId,
                name: m.name || 'Portal user',
                initials: this.initialsFor(m.name),
                meta: metaParts.join(' · ') || 'No contact details',
                saving: saving,
                saved: this.savedTeam[m.contactId] === true && !saving,
                expanded: expanded,
                expandedAttr: expanded ? 'true' : 'false',
                toggleLabel: expanded ? 'Hide' : 'Edit access',
                toggleIcon: expanded ? 'utility:chevronup' : 'utility:chevrondown',
                summaryChips: chips,
                roleOptions: roleOptions,
                featureOptions: featureOptions,
                hasLocationOptions: locationOptions.length > 0,
                locationOptions: locationOptions
            };
        });
    }

    get dealerLocations() {
        const dir = this.teamData;
        if (!dir || !dir.locations) {
            return [];
        }
        return dir.locations.map((l) => {
            const metaParts = [l.city, l.province, l.coverageType ? l.coverageType + ' coverage' : '']
                .filter(function (v) { return v; });
            const statusLabel = l.status || (l.isActive ? 'Active' : 'Inactive');
            const isActiveStatus = this.normalize(statusLabel) === 'active';
            return {
                locationId: l.locationId,
                name: l.name || 'Dealer location',
                siteCode: l.siteCode || '',
                meta: metaParts.join(' · '),
                statusLabel: statusLabel,
                statusClass: isActiveStatus ? 'pill pill-success' : (l.isActive === false ? 'pill pill-danger' : 'pill pill-warn'),
                showStatus: !isActiveStatus,
                inactive: l.isActive === false,
                unverified: l.status !== undefined && l.status !== null && l.status !== 'Active' && l.isActive !== false,
                label: l.siteCode ? (l.name || 'Dealer location') + ' (' + l.siteCode + ')' : (l.name || 'Dealer location')
            };
        });
    }

    get hasDealerLocations() {
        return this.dealerLocations.length > 0;
    }

    get locationSaveLabel() {
        return this.locationSaving ? 'Creating…' : 'Create location';
    }

    get nameError() {
        return this.fieldErrors && this.fieldErrors.name ? this.fieldErrors.name : null;
    }

    get siteCodeError() {
        return this.fieldErrors && this.fieldErrors.siteCode ? this.fieldErrors.siteCode : null;
    }

    buildSelectOptions(options) {
        return (options || []).map((o) => ({ label: o.label, value: o.value }));
    }

    get provinceOptions() {
        return this.buildSelectOptions(this.teamData ? this.teamData.provinceOptions : []);
    }

    get locationStatusOptions() {
        return this.buildSelectOptions(this.teamData ? this.teamData.locationStatusOptions : []);
    }

    get coverageTypeOptions() {
        return this.buildSelectOptions(this.teamData ? this.teamData.coverageTypeOptions : []);
    }

    get scopeClass() {
        if (this.data && this.data.accessDenied) {
            return 'scope-card denied';
        }
        return 'scope-card';
    }

    get scopeNumber() {
        if (!this.data || !this.data.scope) {
            return 0;
        }
        const count = this.data.scope.visibleApplicationCount;
        return count === undefined || count === null ? 0 : count;
    }
}