package org.moonfin.androidtv

import androidx.core.content.FileProvider

/** Lets the system installer read a downloaded update. A subclass so its
 * manifest entry can't merge with a plugin's FileProvider. */
class UpdateFileProvider : FileProvider()
