#pragma once

#include <QString>

#include <functional>

// One participant per editor, including hidden windows which own a draft.
// Complete exactly once, after publication is confirmed. Failure keeps the
// editor and its draft open. The caller checks again for newer changes.
class KitSaveParticipant {
public:
    using SaveResult = std::function<void(bool, const QString &)>;
    virtual ~KitSaveParticipant() = default;
    virtual bool hasUnsavedChanges() const = 0;
    virtual bool isSaving() const { return false; }
    virtual void saveChanges(SaveResult done) = 0;
    // Called only for an explicit Discard on the final close path.
    virtual void discardChanges() = 0;
};
